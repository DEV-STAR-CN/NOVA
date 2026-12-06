// Nova: classification and the final-request filter of the tool policy.
//
// Three layers share one [ToolPolicySnapshot]:
//   1. declaration — `ToolHandlerService.buildToolDefinitions` keeps a tool out
//      of the request in the first place;
//   2. final request — [ToolRequestPolicy.apply] re-checks the encoded body, so
//      a custom body / assistant body / model override that puts a forbidden
//      tool, plugin, or hosted fetch declaration back cannot win;
//   3. execution — `ToolHandlerService.buildToolCallHandler` refuses to run a
//      call whose capability is off, even if a stale declaration reaches it.
//
// The classifier only recognises tools it can prove read a page: the client
// `fetch_url` tool, the built-in @kelivo/fetch server, the browser tool, and
// provider-hosted URL readers identified by their wire type. A user MCP server
// is never classified by its name alone.

import 'dart:async';
import 'dart:convert';

import '../../models/tool_policy.dart';
import '../../providers/settings_provider.dart';
import '../browser/browser_tools_service.dart';
import 'builtin_tools.dart';
import 'request_history_context.dart';
import '../search/search_tool_service.dart';
import '../search/web_fetch_tool_service.dart';
import '../tools/virtual_tools/dev_search_config.dart';

/// Wire shape a tool declaration uses in one request body.
enum _Wire { chat, responses, claude, google }

/// Tools that really read a web page, and nothing else.
abstract final class ToolFetchClassifier {
  /// The client tool that fetches a page itself.
  static String get clientFetchToolName => WebFetchToolService.toolName;

  /// The tool of the in-memory MCP server that fetches pages for the model.
  static const String builtInFetchServerToolName = 'kelivo_fetch';

  /// The local tool that drives a browser tab.
  static String get browserToolName => BrowserToolsService.toolName;

  /// Function names that are fetch capabilities by contract.
  static bool isClientFetchName(String name) =>
      name == clientFetchToolName ||
      name == builtInFetchServerToolName ||
      name == browserToolName;

  /// Provider-hosted tool types that read a URL on the vendor side:
  /// Anthropic `web_fetch*`, OpenRouter `openrouter:web_fetch`, OpenAI-shape
  /// `web_fetch`, Gemini `url_context`. Search types are not fetch types.
  static bool isHostedFetchType(Object? type) {
    final value = type?.toString().trim().toLowerCase() ?? '';
    if (value.isEmpty) return false;
    if (value == 'web_fetch' || value == 'web_fetch_preview') return true;
    if (value.startsWith('web_fetch_') || value.startsWith('web_fetch:')) {
      return true;
    }
    if (value.endsWith(':web_fetch')) return true;
    if (value == 'url_context' || value == 'urlcontext') return true;
    return false;
  }

  /// Gemini declares a hosted tool as a key, not as a type.
  static bool isHostedFetchKey(String key) =>
      key == 'urlContext' || key == 'url_context';

  /// Provider-hosted *search* declarations. The DEV search replaces them for
  /// its generation, but ordinary turns keep them exactly as configured.
  static bool isHostedSearchType(Object? type) {
    final value = type?.toString().trim().toLowerCase() ?? '';
    if (value.isEmpty) return false;
    if (value == 'web_search' || value == 'web_search_preview') return true;
    if (value.startsWith('web_search_') || value.startsWith('web_search:')) {
      return true;
    }
    if (value.endsWith(':web_search')) return true;
    // Vercel Gateway's Perplexity search tool.
    if (value.endsWith(':perplexity_search') || value == 'perplexity_search') {
      return true;
    }
    return false;
  }

  /// Whether a wire tool entry is a hosted search declaration.
  static bool isHostedSearchEntry(Map<dynamic, dynamic> tool) {
    if (isHostedSearchType(tool['type'])) return true;
    if (tool.containsKey('googleSearch') || tool.containsKey('google_search')) {
      return true;
    }
    return false;
  }

  /// Whether a wire tool entry is a hosted URL reader.
  static bool isHostedFetchEntry(Map<dynamic, dynamic> tool) {
    if (isHostedFetchType(tool['type'])) return true;
    for (final key in tool.keys) {
      if (key is String && isHostedFetchKey(key)) return true;
    }
    return false;
  }
}

/// Builds the snapshot a generation runs with.
abstract final class ToolPolicies {
  /// A normal chat turn.
  ///
  /// Ordinary chat keeps today's behaviour exactly: `webFetchMode` only
  /// decides the client `fetch_url` declaration (checked where that tool is
  /// declared). The all-known-fetch policy and the pinned search declaration
  /// only apply while the DEV search is the backend selected for this
  /// generation, and the snapshot — never the live setting — decides for the
  /// rest of the round.
  static ToolPolicySnapshot chat({
    DevSearchConfig? devSearch,
    bool searchDeclared = true,
    Set<String> builtInFetchToolNames = const <String>{},
  }) {
    if (devSearch == null) return ToolPolicySnapshot.chat;
    return ToolPolicySnapshot(
      webFetchAllowed: false,
      // The DEV search replaces native search for its generation; ordinary
      // turns keep the configured hosted search untouched.
      hostedSearchAllowed: false,
      blockedFetchToolNames: {
        WebFetchToolService.toolName,
        ToolFetchClassifier.browserToolName,
        ...builtInFetchToolNames,
      },
      // Pinning only restores a declaration the request was going to carry:
      // a turn that never declares the search tool must not gain one.
      pinnedDeclarations: searchDeclared
          ? {SearchToolService.toolName: SearchToolService.getToolDefinition()}
          : null,
    );
  }

  /// The DEV search config that drives this generation, or null when the DEV
  /// search is not the backend selected for it.
  ///
  /// Activation is the persisted selection, not the Debug switch alone: a
  /// configured but unchosen DEV search must never take over a real search.
  static DevSearchConfig? selectedDevSearch(SettingsProvider settings) =>
      settings.devSearchSelected ? settings.devSearch : null;

  /// The DEV search execution model.
  ///
  /// With web access on it admits exactly the app's own `search_web`
  /// declaration — same name, same schema — and nothing else, so a raw body or
  /// a provider-side function that reuses the name is dropped.
  static ToolPolicySnapshot devExecution({required bool webAccess}) {
    final declaration = devSearchDeclaration();
    final name = SearchToolService.toolName;
    return ToolPolicySnapshot.devExecution(
      webAccess: webAccess,
      searchToolName: name,
      declarationFingerprints: {
        name: ToolRequestPolicy.declarationFingerprint(declaration)!,
      },
      pinnedDeclarations: {name: declaration},
    );
  }

  /// The one controlled search the DEV execution model may carry.
  static Map<String, dynamic> devSearchDeclaration() =>
      SearchToolService.getToolDefinition();
}

/// Rewrites the encoded request body so the policy also covers raw overrides.
abstract final class ToolRequestPolicy {
  /// Schema identity of a wire tool declaration: function name plus its
  /// parameter schema, order-insensitive. The description is not part of it, so
  /// a user-edited description still matches its tool.
  static String? declarationFingerprint(Map<dynamic, dynamic> tool) {
    final name = _functionNameOf(tool);
    if (name == null) return null;
    final function = tool['function'];
    final Object? parameters = function is Map
        ? function['parameters']
        : (tool['input_schema'] ?? tool['inputSchema'] ?? tool['parameters']);
    return '$name\u0000${_canonicalJson(parameters ?? const <String, dynamic>{})}';
  }

  static String _canonicalJson(Object? value) {
    if (value == null) return 'null';
    if (value is Map) {
      final keys = [for (final key in value.keys) key.toString()]..sort();
      return '{${keys.map((key) => '${jsonEncode(key)}:${_canonicalJson(value[key])}').join(',')}}';
    }
    if (value is Iterable) {
      return '[${value.map(_canonicalJson).join(',')}]';
    }
    return jsonEncode(value);
  }

  /// Returns [body] unchanged when [policy] restricts nothing.
  static Map<String, dynamic> apply(
    Map<String, dynamic> body,
    ToolPolicySnapshot policy,
  ) {
    if (policy.isUnrestricted) return body;
    var result = body;
    final tools = body['tools'];
    if (tools is List) {
      final kept = <dynamic>[];
      var changed = false;
      for (final raw in tools) {
        if (raw is! Map) {
          kept.add(raw);
          continue;
        }
        final tool = Map<String, dynamic>.from(raw);
        final filtered = _keepTool(tool, policy);
        if (identical(filtered, tool)) {
          kept.add(raw);
        } else {
          changed = true;
          if (filtered != null) kept.add(filtered);
        }
      }
      if (changed) {
        result = Map<String, dynamic>.from(result);
        if (kept.isEmpty) {
          result
            ..remove('tools')
            ..remove('tool_choice');
        } else {
          result['tools'] = kept;
        }
      }
    }
    if (policy.isDevExecution) {
      result = _restrictToDevExecution(result, policy);
    }
    result = _withoutHostedSearchControls(result, policy);
    result = _pinDeclarations(result, policy);
    return result;
  }

  /// Removes the body-level hosted-search switches a provider would otherwise
  /// keep using after its declaration was taken away.
  ///
  /// Only documented search forms are touched: OpenRouter's web `plugins`
  /// entry, DashScope's `enable_search`/`enable_search_extension` flags and the
  /// Vercel Perplexity tool (handled by [ToolFetchClassifier.isHostedSearchType]
  /// in the tools list). Other plugin entries and capability flags are left
  /// exactly as the user configured them.
  static Map<String, dynamic> _withoutHostedSearchControls(
    Map<String, dynamic> body,
    ToolPolicySnapshot policy,
  ) {
    if (policy.hostedSearchAllowed) return body;
    var result = body;
    void edit(void Function(Map<String, dynamic> body) change) {
      final next = Map<String, dynamic>.from(result);
      change(next);
      result = next;
    }

    final plugins = result['plugins'];
    if (plugins is List &&
        plugins.any(
          (plugin) =>
              plugin is Map && BuiltInToolsHelper.isOpenRouterWebPlugin(plugin),
        )) {
      edit((body) {
        final kept = [
          for (final plugin in plugins)
            if (!(plugin is Map &&
                BuiltInToolsHelper.isOpenRouterWebPlugin(plugin)))
              plugin,
        ];
        if (kept.isEmpty) {
          body.remove('plugins');
        } else {
          body['plugins'] = kept;
        }
      });
    }
    if (result['enable_search'] == true) {
      edit((body) => body.remove('enable_search'));
    }
    if (result['enable_search_extension'] == true) {
      edit((body) => body.remove('enable_search_extension'));
    }
    return result;
  }

  /// Keeps each pinned declaration on the wire exactly once.
  ///
  /// A raw body override can drop the tools list or add a second entry with
  /// the same name; the app's own declaration is restored and duplicates of it
  /// collapse to the first one. Unrelated entries are left untouched.
  static Map<String, dynamic> _pinDeclarations(
    Map<String, dynamic> body,
    ToolPolicySnapshot policy,
  ) {
    final pinned = policy.pinnedDeclarations;
    if (pinned == null || pinned.isEmpty) return body;
    final raw = body['tools'];
    final tools = <Map<String, dynamic>>[
      for (final entry in raw is List ? raw : const <Object?>[])
        if (entry is Map) Map<String, dynamic>.from(entry),
    ];
    var changed = tools.length != (raw is List ? raw.length : 0);
    final deduped = <Map<String, dynamic>>[];
    for (final tool in tools) {
      final stripped = _withoutPinnedName(tool, pinned);
      if (identical(stripped, tool)) {
        deduped.add(tool);
      } else {
        changed = true;
        if (stripped != null) deduped.add(stripped);
      }
    }
    final wire = _inferWire(body, deduped);
    var next = deduped;
    for (final entry in pinned.entries) {
      next = _withPinnedDeclaration(next, entry.key, entry.value, wire);
      changed = true;
    }
    if (!changed) return body;
    final updated = Map<String, dynamic>.from(body);
    if (next.isEmpty) {
      updated.remove('tools');
      return updated;
    }
    updated['tools'] = next;
    if (wire == _Wire.chat && updated['tool_choice'] == null) {
      updated['tool_choice'] = 'auto';
    }
    return updated;
  }

  /// Removes pinned names from [tool], including inside a Gemini wrapper.
  ///
  /// Returns [tool] itself when nothing matched, null when the entry is gone,
  /// and a copy with the remaining declarations otherwise.
  static Map<String, dynamic>? _withoutPinnedName(
    Map<String, dynamic> tool,
    Map<String, Map<String, dynamic>> pinned,
  ) {
    final key = tool.containsKey('functionDeclarations')
        ? 'functionDeclarations'
        : (tool.containsKey('function_declarations')
              ? 'function_declarations'
              : null);
    if (key != null) {
      final declarations = tool[key];
      if (declarations is List) {
        final kept = [
          for (final declaration in declarations)
            if (!(declaration is Map &&
                pinned.containsKey((declaration['name'] ?? '').toString())))
              declaration,
        ];
        if (kept.length == declarations.length) return tool;
        if (kept.isEmpty) return null;
        return Map<String, dynamic>.from(tool)..[key] = kept;
      }
    }
    final name = _functionNameOf(tool);
    if (name != null && pinned.containsKey(name)) return null;
    return tool;
  }

  static List<Map<String, dynamic>> _withPinnedDeclaration(
    List<Map<String, dynamic>> tools,
    String name,
    Map<String, dynamic> canonical,
    _Wire wire,
  ) {
    if (wire == _Wire.google) {
      final declaration = _declarationBody(canonical);
      for (var i = 0; i < tools.length; i++) {
        final entry = tools[i];
        final key = entry.containsKey('functionDeclarations')
            ? 'functionDeclarations'
            : (entry.containsKey('function_declarations')
                  ? 'function_declarations'
                  : null);
        if (key == null) continue;
        final declarations = entry[key] is List
            ? List<dynamic>.of(entry[key] as List)
            : <dynamic>[];
        return [
          for (var j = 0; j < tools.length; j++)
            if (j == i)
              Map<String, dynamic>.from(entry)
                ..[key] = [...declarations, declaration]
            else
              tools[j],
        ];
      }
    }
    return [...tools, _wireDeclaration(canonical, wire)];
  }

  static Map<String, dynamic> _wireDeclaration(
    Map<String, dynamic> canonical,
    _Wire wire,
  ) {
    final function = _declarationBody(canonical);
    switch (wire) {
      case _Wire.chat:
        return {'type': 'function', 'function': function};
      case _Wire.responses:
        return {'type': 'function', ...function};
      case _Wire.claude:
        return {
          'name': function['name'],
          if (function['description'] != null)
            'description': function['description'],
          'input_schema': function['parameters'] ?? const <String, dynamic>{},
        };
      case _Wire.google:
        return {
          'functionDeclarations': [function],
        };
    }
  }

  static Map<String, dynamic> _declarationBody(Map<String, dynamic> canonical) {
    final function = canonical['function'];
    return function is Map
        ? Map<String, dynamic>.from(function)
        : Map<String, dynamic>.from(canonical);
  }

  static _Wire _inferWire(
    Map<String, dynamic> body,
    List<Map<String, dynamic>> tools,
  ) {
    // A sender that knows its own wire format always wins.
    switch (RequestHistoryContext.current?.format) {
      case HistoryWireFormat.claude:
        return _Wire.claude;
      case HistoryWireFormat.google:
        return _Wire.google;
      case HistoryWireFormat.responses:
        return _Wire.responses;
      case HistoryWireFormat.chatCompletions:
        return _Wire.chat;
      case null:
        break;
    }
    for (final tool in tools) {
      if (tool['function'] is Map) return _Wire.chat;
      if (tool['functionDeclarations'] is List ||
          tool['function_declarations'] is List) {
        return _Wire.google;
      }
      if (tool['input_schema'] != null || tool['inputSchema'] != null) {
        return _Wire.claude;
      }
      if (tool['type'] == 'function' && tool['name'] != null) {
        return _Wire.responses;
      }
    }
    // Body shapes that do not depend on optional fields: Google carries
    // `contents`, Responses carries `input`, Claude marks every message part
    // with a `type` (`tool_use`/`tool_result` never appear in Chat
    // Completions), and Chat Completions is the remaining `messages` body.
    if (body['contents'] != null) return _Wire.google;
    if (body['input'] != null) return _Wire.responses;
    if (body['system'] != null) return _Wire.claude;
    if (_hasClaudeParts(body['messages'])) return _Wire.claude;
    return _Wire.chat;
  }

  static bool _hasClaudeParts(Object? messages) {
    if (messages is! List) return false;
    for (final message in messages) {
      if (message is! Map) continue;
      final content = message['content'];
      if (content is! List) continue;
      for (final part in content) {
        if (part is! Map) continue;
        switch (part['type']) {
          case 'tool_use' || 'tool_result' || 'thinking' || 'redacted_thinking':
            return true;
        }
      }
    }
    return false;
  }

  /// Null when the entry is dropped, the same instance when it is kept as is,
  /// or a replaced entry when only some of its Gemini declarations survive.
  static Map<String, dynamic>? _keepTool(
    Map<String, dynamic> tool,
    ToolPolicySnapshot policy,
  ) {
    final declarations =
        tool['functionDeclarations'] ?? tool['function_declarations'];
    if (declarations is List) {
      // One Gemini entry can hold several declarations; filter them in place.
      final key = tool.containsKey('functionDeclarations')
          ? 'functionDeclarations'
          : 'function_declarations';
      final kept = <dynamic>[];
      var changed = false;
      for (final declaration in declarations) {
        final allow = declaration is Map
            ? (policy.allowedToolNames != null
                  ? _allowsDeclaration(declaration, policy)
                  : _allowsOpenDeclaration(declaration, policy))
            : false;
        if (allow) {
          kept.add(declaration);
        } else {
          changed = true;
        }
      }
      if (!changed) return tool;
      if (kept.isEmpty) return null;
      return Map<String, dynamic>.from(tool)..[key] = kept;
    }
    if (policy.allowedToolNames != null) {
      return _allowsDeclaration(tool, policy) ? tool : null;
    }
    return _allowsOpenDeclaration(tool, policy) ? tool : null;
  }

  /// A declaration the policy did not allow-list: it survives unless it is a
  /// fetch capability this generation proved to be one, or a hosted search the
  /// DEV search replaced.
  static bool _allowsOpenDeclaration(
    Map<dynamic, dynamic> tool,
    ToolPolicySnapshot policy,
  ) {
    if (ToolFetchClassifier.isHostedFetchEntry(tool)) {
      return policy.webFetchAllowed;
    }
    if (ToolFetchClassifier.isHostedSearchEntry(tool)) {
      return policy.hostedSearchAllowed;
    }
    final name = _functionNameOf(tool);
    if (name != null && policy.blockedFetchToolNames.contains(name)) {
      return false;
    }
    return true;
  }

  /// Allow-list match, including the schema identity when the policy carries
  /// one: a function that reuses an allowed name with a different schema is not
  /// the tool the policy admits.
  static bool _allowsDeclaration(
    Map<dynamic, dynamic> tool,
    ToolPolicySnapshot policy,
  ) {
    final name = _functionNameOf(tool);
    if (name == null || !policy.allowsName(name)) return false;
    final expected = policy.allowedDeclarationFingerprints?[name];
    if (expected == null) return true;
    return declarationFingerprint(tool) == expected;
  }

  /// The DEV execution model may only carry its one controlled search; every
  /// other capability knob is removed with it.
  static Map<String, dynamic> _restrictToDevExecution(
    Map<String, dynamic> body,
    ToolPolicySnapshot policy,
  ) {
    final allowed = policy.allowedToolNames ?? const <String>{};
    var result = body;
    void edit(void Function(Map<String, dynamic> body) change) {
      final next = Map<String, dynamic>.from(result);
      change(next);
      result = next;
    }

    if (result.containsKey('web_search_options')) {
      edit((body) => body.remove('web_search_options'));
    }
    if (result.containsKey('plugins')) edit((body) => body.remove('plugins'));
    final include = result['include'];
    if (include is List &&
        include.any((item) => item == 'web_search_call.action.sources')) {
      edit((body) {
        final kept = [
          for (final item in include)
            if (item != 'web_search_call.action.sources') item,
        ];
        if (kept.isEmpty) {
          body.remove('include');
        } else {
          body['include'] = kept;
        }
      });
    }

    final tools = result['tools'];
    if (allowed.isEmpty && tools != null) {
      edit((body) {
        body
          ..remove('tools')
          ..remove('tool_choice')
          ..remove('toolConfig')
          ..remove('tool_config');
      });
    } else if (tools != null && result['toolConfig'] is Map) {
      edit((body) {
        body['toolConfig'] = _restrictFunctionCallingConfig(
          body['toolConfig'] as Map,
          allowed,
        );
      });
    } else if (tools == null && result['tool_choice'] != null) {
      edit((body) => body.remove('tool_choice'));
    }

    final choice = result['tool_choice'];
    if (choice != null && !_choiceAllowed(choice, allowed)) {
      edit((body) => body.remove('tool_choice'));
    }
    return result;
  }

  static Map<String, dynamic> _restrictFunctionCallingConfig(
    Map config,
    Set<String> allowed,
  ) {
    final next = Map<String, dynamic>.from(config);
    for (final key in ['functionCallingConfig', 'function_calling_config']) {
      final raw = next[key];
      if (raw is! Map) continue;
      final calling = Map<String, dynamic>.from(raw);
      final namesKey = calling.containsKey('allowedFunctionNames')
          ? 'allowedFunctionNames'
          : 'allowed_function_names';
      final names = calling[namesKey];
      if (names is List) {
        final kept = [
          for (final name in names)
            if (allowed.contains(name?.toString())) name,
        ];
        if (kept.isEmpty) {
          next.remove(key);
          continue;
        }
        calling[namesKey] = kept;
      }
      next[key] = calling;
    }
    return next;
  }

  static bool _choiceAllowed(Object? choice, Set<String> allowed) {
    if (allowed.isEmpty) return false;
    if (choice is String) return choice == 'auto' || choice == 'none';
    if (choice is Map) {
      final type = choice['type'];
      if (type == 'auto' || type == 'none' || type == 'any') return true;
      final function = choice['function'];
      final name =
          (choice['name'] ?? (function is Map ? function['name'] : null))
              ?.toString();
      return name != null && allowed.contains(name);
    }
    return false;
  }

  /// Function name of a wire tool entry, or null for a hosted entry.
  static String? _functionNameOf(Map<dynamic, dynamic> tool) {
    final function = tool['function'];
    if (function is Map) {
      final name = function['name'];
      if (name is String && name.isNotEmpty) return name;
    }
    // Claude client tools carry `input_schema`; the hosted ones carry `type`.
    if (tool['input_schema'] != null || tool['inputSchema'] != null) {
      final name = tool['name'];
      if (name is String && name.isNotEmpty) return name;
    }
    if ((tool['type']?.toString() ?? '') == 'function') {
      final name = tool['name'];
      if (name is String && name.isNotEmpty) return name;
    }
    return null;
  }
}

/// The policy of the request currently being prepared.
///
/// Ambient like [RequestToolDeclarations]: the final encode runs deep inside
/// the provider adapters, which hold no settings of their own. A generation
/// without a policy behaves like [ToolPolicySnapshot.chat].
abstract final class ToolPolicyAmbient {
  static final Object _key = Object();

  static ToolPolicySnapshot get current =>
      (Zone.current[_key] as ToolPolicySnapshot?) ?? ToolPolicySnapshot.chat;

  /// Runs [action] with [policy] as the current request policy, including the
  /// asynchronous work a stream subscription starts later.
  static Stream<T> runStream<T>(
    ToolPolicySnapshot policy,
    Stream<T> Function() action,
  ) {
    if (policy == ToolPolicySnapshot.chat) return action();
    return Stream<T>.multi((controller) {
      late Zone requestZone;
      final subscription = runZoned(() {
        requestZone = Zone.current;
        return action().listen(
          controller.addSync,
          onError: controller.addErrorSync,
          onDone: controller.closeSync,
        );
      }, zoneValues: {_key: policy});
      controller.onPause = () => requestZone.run(subscription.pause);
      controller.onResume = () => requestZone.run(subscription.resume);
      controller.onCancel = () => requestZone.run(subscription.cancel);
    });
  }

  static Future<T> run<T>(
    ToolPolicySnapshot policy,
    Future<T> Function() action,
  ) {
    if (policy == ToolPolicySnapshot.chat) return action();
    return runZoned(action, zoneValues: {_key: policy});
  }
}
