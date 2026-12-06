import 'dart:async';

import '../auth/claude_oauth_request.dart' show encodeClaudeOAuthToolName;

/// Client functions advertised in the latest HTTP round of this generation.
/// Provider-specific tool selection and custom bodies can replace the app's
/// original definitions before each send.
class RequestToolDeclarations {
  static RequestToolDeclarations? get current =>
      Zone.current[RequestToolDeclarations] as RequestToolDeclarations?;

  Set<String> _names = const {};
  bool _claudeOAuth = false;

  /// Identity of the assistant response whose tool calls are being executed.
  ///
  /// The round rotates it, so every call the response emits shares one token —
  /// including Claude's streaming `ToolCallEnd`, which arrives one call at a
  /// time and cannot be batched from a call list or from a clock. The HTTP
  /// attempt does not rotate it, so a retried attempt stays in the same batch.
  Object _batchToken = Object();
  int _batchSerial = 0;
  final Set<Object> _claimedSearches = <Object>{};

  Object get searchBatchToken => _batchToken;

  /// Stable string identity of the current assistant response.
  ///
  /// Handed to the virtual tools, whose per-batch admission is keyed by it.
  String get searchBatchId => 'batch-$_batchSerial';

  /// Claims the one search a response may run, when its policy limits it.
  ///
  /// Returns false when this response already claimed its search, whether that
  /// call succeeded or failed: the remaining calls must stay busy rather than
  /// retry the same search inside one response.
  bool claimSearchBatch() => _claimedSearches.add(_batchToken);

  static Set<String> _functionNames(Object? tools) {
    final names = <String>{};
    if (tools is! List) return names;
    for (final tool in tools.whereType<Map>()) {
      switch (tool) {
        case {'type': 'function', 'function': {'name': final String name}}:
        case {'type': 'function', 'name': final String name}:
        case {'name': final String name, 'input_schema': Map()}:
          names.add(name);
        default:
          final declarations =
              tool['functionDeclarations'] ?? tool['function_declarations'];
          if (declarations is List) {
            for (final declaration in declarations) {
              if (declaration case {'name': final String name}) names.add(name);
            }
          }
      }
    }
    return names;
  }

  void record(Map<String, dynamic> body, {bool claudeOAuth = false}) {
    final names = _functionNames(body['tools']);
    // A request may retain schemas for prompt caching while restricting which
    // functions the model can actually choose.
    switch (body['tool_choice']) {
      case 'none' || {'type': 'none'}:
        names.clear();
      case {'type': 'function', 'function': {'name': final String forced}}:
      case {'type': 'function' || 'tool', 'name': final String forced}:
        names.retainAll([forced]);
      case {
        'type': 'allowed_tools',
        'allowed_tools': {'tools': final List allowed},
      }:
      case {'type': 'allowed_tools', 'tools': final List allowed}:
        names.retainAll(_functionNames(allowed));
      case {'type': final String type} when type != 'auto' && type != 'any':
        names.clear(); // A provider-hosted or custom tool was forced.
    }
    final config = body['toolConfig'] ?? body['tool_config'];
    if (config is Map) {
      final calling =
          config['functionCallingConfig'] ?? config['function_calling_config'];
      if (calling is Map) {
        if (calling['mode'] == 'NONE') names.clear();
        final allowed =
            calling['allowedFunctionNames'] ??
            calling['allowed_function_names'];
        if (allowed is List && allowed.isNotEmpty) names.retainAll(allowed);
      }
    }
    _names = names;
    _claudeOAuth = claudeOAuth;
  }

  /// Starts the next assistant response of this generation.
  ///
  /// Rotation belongs to the round, not to the HTTP attempt: a retried attempt
  /// re-sends the same response and must not gain a second search.
  void roundStarted() {
    _batchSerial++;
    _batchToken = Object();
  }

  String? advertisedName(String name) {
    if (!_names.contains(name)) return null;
    // The authenticated Claude transport prefixes names after body encoding.
    return _claudeOAuth ? encodeClaudeOAuthToolName(name) : name;
  }
}
