// Nova: the shared executor of the virtual tools.
//
// Both modes run the selected execution model:
//
//  * network on  — the model is streamed with exactly one tool declaration,
//    the canonical `search_web`, and an `onToolCall` callback that performs the
//    controlled search (preferred engine first, then a random order without
//    repeats). Its validated items are accumulated and fed to later attempts.
//  * network off — the same call runs with no tools.
//
// The accumulated answer is validated strictly against the tool's format: the
// DEV tool requires a JSON object, a custom tool requires text or any valid
// JSON depending on its result mode. Only a validated value is wrapped. Errors
// and format failures share one retry in total, the transport never retries on
// its own, and a cancelled generation is not retried and records no result.

import 'dart:convert';
import 'dart:math';

import 'package:flutter/widgets.dart' show Locale;

import '../../../models/auto_retry_options.dart';
import '../../../providers/settings_provider.dart' show ProviderConfig;
import '../../api/chat_api_service.dart';
import '../../api/request_history_context.dart';
import '../../api/request_image_context.dart';
import '../../api/stream/stream_chunk.dart';
import '../../api/tool_request_policy.dart' show ToolPolicies;
import '../../search/search_service.dart';
import 'custom_test_tool.dart';
import 'dev_search_config.dart';
import 'virtual_search_adapter.dart';
import 'virtual_tool_definitions.dart' show buildDevSearchDefinition;
import 'virtual_tool_native.dart';
import 'virtual_tool_prompt.dart';
import 'virtual_tool_state.dart';

/// Retry policy for every virtual tool model call: the executor owns the one
/// retry, so the transport must not add its own.
final AutoRetryOptions virtualToolDisabledRetry = AutoRetryOptions(
  enabled: false,
  maxRetries: 0,
  initialDelayMs: 0,
  multiplier: 1,
  maxDelayMs: 0,
  jitter: false,
  retryOnNetworkError: false,
  retryStatusCodes: const <int>{},
  retryKeywords: const <String>[],
  stopKeywords: const <String>[],
);

/// Request id of one model attempt, so Stop can cancel a child call.
String virtualToolChildRequestId(String? parentRequestId, int attempt) {
  final parent = (parentRequestId ?? '').trim();
  final suffix = 'virtual$attempt';
  return parent.isEmpty ? suffix : '$parent::$suffix';
}

/// One execution-model call.
class VirtualModelPrompt {
  const VirtualModelPrompt({
    required this.config,
    required this.modelId,
    required this.messages,
    this.tools,
    this.onToolCall,
    this.requestId,
  });

  final ProviderConfig config;
  final String modelId;

  /// `[system, user]` wire messages.
  final List<Map<String, dynamic>> messages;

  /// Exactly the tools the model may call; null means no tools.
  final List<Map<String, dynamic>>? tools;

  /// Executes a tool call made by the model.
  final ToolCallHandler? onToolCall;

  /// Child request id of this attempt; see [virtualToolChildRequestId].
  final String? requestId;
}

/// Runs one execution-model call and returns its accumulated text.
typedef VirtualModelTransport =
    Future<String> Function(VirtualModelPrompt prompt);

/// A child request never inherits the parent's history or image projection.
///
/// Both contexts live in zones, so the child stream is driven inside a zone
/// without either of them. Batch counters of the parent therefore never move
/// and no parent history or image body reaches the execution model.
Stream<T> virtualToolIsolatedRequest<T>(Stream<T> Function() action) =>
    RequestImageContext.without(() => RequestHistoryContext.without(action));

/// Production transport: streamed call, tool loop handled by the app, no
/// auto-retry.
Future<String> defaultVirtualModelTransport(VirtualModelPrompt prompt) async {
  final buffer = StringBuffer();
  final stream = virtualToolIsolatedRequest(
    () => ChatApiService.sendMessageStream(
      config: prompt.config,
      modelId: prompt.modelId,
      messages: prompt.messages,
      tools: prompt.tools,
      onToolCall: prompt.onToolCall,
      retryOverride: virtualToolDisabledRetry,
      builtInToolMode: BuiltInToolMode.none,
      stream: true,
      // Tools and the tool handler are dropped by a text-only request, so the
      // DEV execution keeps them; media parsing stays off.
      textOnly: false,
      skipImageParsing: true,
      requestId: prompt.requestId,
      toolPolicy: ToolPolicies.devExecution(
        webAccess: prompt.tools != null && prompt.tools!.isNotEmpty,
      ),
    ),
  );
  await for (final chunk in stream) {
    if (chunk is TextDelta) buffer.write(chunk.text);
  }
  return buffer.toString();
}

/// One DEV search call.
class VirtualDevSearchRequest {
  const VirtualDevSearchRequest({
    required this.config,
    this.arguments = const <String, dynamic>{},
    this.services = const <SearchServiceOptions>[],
    this.commonOptions = const SearchCommonOptions(),
    this.locale,
    this.latestUserText,
    this.modelConfig,
    this.state,
    this.batchId,
    this.roundResults = const <Map<String, dynamic>>[],
    this.now,
    this.isCancelled,
    this.requestId,
    this.onSearchAttempt,
    this.onChildRequestId,
  });

  final DevSearchConfig config;

  /// Arguments the model passed to `search_web`.
  final Map<String, dynamic> arguments;

  /// Every configured engine; the preferred one is tried first.
  final List<SearchServiceOptions> services;

  final SearchCommonOptions commonOptions;
  final Locale? locale;

  /// Body of the latest current user message; the only source of the
  /// `{{instruction}}` tags.
  final String? latestUserText;

  /// Provider config of the selected model, resolved by the caller.
  final ProviderConfig? modelConfig;

  /// Round admission and accumulated results, owned by the dispatcher.
  final VirtualToolRoundState? state;

  /// Identity of the assistant response whose tool calls run now.
  final String? batchId;

  /// Valid results already collected this round.
  final List<Map<String, dynamic>> roundResults;

  final DateTime? now;
  final bool Function()? isCancelled;

  /// Parent request id; each child attempt derives its own from it.
  final String? requestId;

  /// DEV status sink: one entry per engine attempt.
  final void Function(VirtualSearchAttempt attempt)? onSearchAttempt;

  /// Reports each child request id before its model call starts.
  final void Function(String requestId)? onChildRequestId;
}

/// One custom test tool call.
class VirtualCustomToolRequest {
  const VirtualCustomToolRequest({
    required this.tool,
    this.arguments = const <String, dynamic>{},
    this.latestUserText,
    this.modelConfig,
    this.roundResults = const <Map<String, dynamic>>[],
    this.now,
    this.isCancelled,
    this.requestId,
    this.onChildRequestId,
  });

  final CustomTestTool tool;
  final Map<String, dynamic> arguments;
  final String? latestUserText;
  final ProviderConfig? modelConfig;
  final List<Map<String, dynamic>> roundResults;
  final DateTime? now;
  final bool Function()? isCancelled;
  final String? requestId;
  final void Function(String requestId)? onChildRequestId;
}

/// Result of one virtual tool call, ready for the chat protocol.
class VirtualToolOutcome {
  const VirtualToolOutcome({
    required this.content,
    required this.ok,
    this.reason,
    this.body,
  });

  /// A JSON result.
  factory VirtualToolOutcome.json(
    Map<String, dynamic> body, {
    bool ok = true,
    String? reason,
  }) => VirtualToolOutcome(
    content: virtualToolContent(body),
    ok: ok,
    reason: reason,
    body: body,
  );

  /// A plain payload returned as is.
  factory VirtualToolOutcome.raw(String content, {String? reason}) =>
      VirtualToolOutcome(content: content, ok: true, reason: reason);

  /// Content string a tool handler returns.
  final String content;

  final bool ok;

  /// Failure code, e.g. `searchFailed` or `cancelled`.
  final String? reason;

  /// Decoded object of a JSON result.
  final Map<String, dynamic>? body;
}

/// Runs virtual tool calls. No state is kept between calls.
class VirtualToolExecutor {
  VirtualToolExecutor({
    VirtualSearchTransport? searchTransport,
    VirtualModelTransport? modelTransport,
    Random? randomSource,
    String Function()? newId,
    DateTime Function()? now,
  }) : _searchTransport = searchTransport ?? defaultVirtualSearchTransport,
       _modelTransport = modelTransport ?? defaultVirtualModelTransport,
       _random = randomSource,
       _newId = newId ?? defaultValueId,
       _now = now ?? DateTime.now;

  final VirtualSearchTransport _searchTransport;
  final VirtualModelTransport _modelTransport;
  final Random? _random;
  final String Function() _newId;
  final DateTime Function() _now;

  /// Runs the DEV search tool: one execution-model call in both modes.
  Future<VirtualToolOutcome> runDevSearch(
    VirtualDevSearchRequest request,
  ) async {
    final config = request.config;
    if (!config.enabled) return _devFailure('tool_disabled');
    if (config.validate() != null) return _devFailure('invalid_config');
    if (_isCancelled(request.isCancelled)) return _devFailure('cancelled');

    final state = request.state;
    final batchId = (request.batchId ?? '').trim();
    // A no-network preparation is admitted once per batch; with the network on
    // the search itself is admitted inside the tool callback.
    final gatedEntry =
        !config.networkSearchEnabled && state != null && batchId.isNotEmpty;
    if (gatedEntry && !state.beginSearch(batchId)) {
      // Busy keeps the ordinary search wording so the model retries naturally.
      return VirtualToolOutcome.json(
        devSearchBusyBody(),
        ok: false,
        reason: 'batch_exhausted',
      );
    }

    final generationItems = <Map<String, dynamic>>[];

    List<Map<String, dynamic>> collected() => <Map<String, dynamic>>[
      ...request.roundResults,
      if (request.roundResults.isEmpty && state != null) ...state.results,
      ...generationItems,
    ];

    Future<Object?> searchTool(
      String name,
      Map<String, dynamic> args, {
      String? toolCallId,
    }) async {
      if (name != DevSearchConfig.toolName) {
        return jsonEncode(devSearchErrorBody());
      }
      // The network-on path exposes one definition and leaves repetition to the
      // provider loop: every callback runs a controlled search.
      if (!config.networkSearchEnabled || _isCancelled(request.isCancelled)) {
        return jsonEncode(devSearchErrorBody());
      }
      final query = virtualCallQuery(args);
      if (query.isEmpty) return jsonEncode(devSearchErrorBody());
      final run = await runVirtualSearch(
        services: request.services,
        query: query,
        commonOptions: request.commonOptions,
        locale: request.locale,
        preferredEngineId: config.preferredEngineId,
        transport: _searchTransport,
        random: _random,
        newId: () => _newId(),
        isCancelled: request.isCancelled,
        onAttempt: request.onSearchAttempt,
      );
      if (!run.ok || _isCancelled(request.isCancelled)) {
        return jsonEncode(devSearchErrorBody());
      }
      final body = devSearchBody(run.items);
      generationItems.add(body);
      state?.addResults([body]);
      return jsonEncode(body);
    }

    try {
      final prepared = await _runAttempts(
        modelConfig: request.modelConfig,
        modelId: config.modelId,
        maxAttempts: DevSearchConfig.maxOutputAttempts,
        isCancelled: request.isCancelled,
        requestId: request.requestId,
        onChildRequestId: request.onChildRequestId,
        prompts: () => buildVirtualPrompts(
          systemTemplate: config.systemTemplate,
          userTemplate: config.userTemplate,
          values: _values(
            arguments: request.arguments,
            latestUserText: request.latestUserText,
            wantsJson: config.wantsJson,
            example: devExample(wantsJson: config.wantsJson),
            now: request.now,
          ),
          results: collected(),
        ),
        tools: () => config.networkSearchEnabled
            ? [buildDevSearchDefinition(config)]
            : null,
        onToolCall: () => config.networkSearchEnabled ? searchTool : null,
        validate: (text) => config.wantsJson
            ? validateDevItemsAnswer(text, results: collected())
            : validateDevResultAnswer(text, results: collected()),
      );
      if (prepared.failure != null) {
        if (gatedEntry) state.endSearch(batchId, succeeded: false);
        return _devFailure(prepared.failure!);
      }
      if (_isCancelled(request.isCancelled)) {
        if (gatedEntry) state.endSearch(batchId, succeeded: false);
        return _devFailure('cancelled');
      }
      // The validated answer is part of the round's rolling history.
      state?.addResults([prepared.value!]);
      if (gatedEntry) state.endSearch(batchId, succeeded: true);
      return VirtualToolOutcome.json(prepared.value!);
    } catch (_) {
      if (gatedEntry) state.endSearch(batchId, succeeded: false);
      return _devFailure('internal_error');
    }
  }

  /// Runs one custom test tool: fixed text, fixed JSON, or a prepared answer
  /// from the selected model. Independent of the search adapter.
  Future<VirtualToolOutcome> runCustomTool(
    VirtualCustomToolRequest request,
  ) async {
    final tool = request.tool;
    if (!tool.enabled) return _customFailure(tool.name, 'tool_disabled');
    final invalid = tool.validate();
    if (invalid != null) return _customFailure(tool.name, invalid);
    if (_isCancelled(request.isCancelled)) {
      return _customFailure(tool.name, 'cancelled');
    }

    switch (tool.resultMode) {
      case CustomTestToolResultMode.fixedText:
        final text = tool.fixedPayload.trim();
        if (text.isEmpty) return _customFailure(tool.name, 'emptyOutput');
        // The user payload is the tool result itself.
        return VirtualToolOutcome.raw(text);
      case CustomTestToolResultMode.fixedJson:
        final decoded = decodeJsonValue(
          tool.fixedPayload,
          fallback: _missingJson,
        );
        if (identical(decoded, _missingJson)) {
          return _customFailure(tool.name, 'invalidJson');
        }
        return VirtualToolOutcome.raw(jsonEncode(decoded));
      case CustomTestToolResultMode.modelText:
      case CustomTestToolResultMode.modelJson:
        final wantsJson = tool.resultMode == CustomTestToolResultMode.modelJson;
        final prepared = await _runAttempts(
          modelConfig: request.modelConfig,
          modelId: tool.modelId,
          maxAttempts: CustomTestTool.maxOutputAttempts,
          isCancelled: request.isCancelled,
          requestId: request.requestId,
          onChildRequestId: request.onChildRequestId,
          prompts: () => buildVirtualPrompts(
            systemTemplate: tool.systemTemplate,
            userTemplate: tool.userTemplate,
            values: _values(
              arguments: request.arguments,
              latestUserText: request.latestUserText,
              wantsJson: wantsJson,
              example: derivedExample(wantsJson: wantsJson),
              now: request.now,
            ),
            results: request.roundResults,
          ),
          tools: () => null,
          onToolCall: () => null,
          // Custom results are user content: never rewritten.
          validate: (text) {
            final trimmed = text.trim();
            if (trimmed.isEmpty) return null;
            if (!wantsJson) return preparedResultBody(trimmed);
            final decoded = decodeJsonValue(trimmed, fallback: _missingJson);
            if (identical(decoded, _missingJson)) return null;
            return preparedResultBody(decoded);
          },
        );
        if (prepared.failure != null) {
          return _customFailure(tool.name, prepared.failure!);
        }
        if (_isCancelled(request.isCancelled)) {
          return _customFailure(tool.name, 'cancelled');
        }
        return VirtualToolOutcome.json(prepared.value!);
    }
  }

  /// Alias matching the data-API wording used in review.
  Future<VirtualToolOutcome> runLocalTestTool(
    VirtualCustomToolRequest request,
  ) => runCustomTool(request);

  VirtualTemplateValues _values({
    required Map<String, dynamic> arguments,
    required String? latestUserText,
    required bool wantsJson,
    required String example,
    required DateTime? now,
  }) => VirtualTemplateValues(
    args: jsonEncode(arguments),
    query: virtualCallQuery(arguments),
    date: virtualDate(now ?? _now()),
    instruction: virtualQueryTags(latestUserText),
    example: example,
  );

  /// Runs the execution model with at most [maxAttempts] calls in total.
  Future<_Prepared> _runAttempts({
    required ProviderConfig? modelConfig,
    required String? modelId,
    required int maxAttempts,
    required bool Function()? isCancelled,
    required String? requestId,
    required void Function(String requestId)? onChildRequestId,
    required VirtualPrompts Function() prompts,
    required List<Map<String, dynamic>>? Function() tools,
    required ToolCallHandler? Function() onToolCall,
    required Map<String, dynamic>? Function(String text) validate,
  }) async {
    final id = (modelId ?? '').trim();
    if (modelConfig == null || id.isEmpty) {
      return const _Prepared.failure('missing_model');
    }
    var lastCode = 'modelFailed';
    final attempts = maxAttempts < 1 ? 1 : maxAttempts;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      if (_isCancelled(isCancelled)) {
        return const _Prepared.failure('cancelled');
      }
      final childId = virtualToolChildRequestId(requestId, attempt);
      onChildRequestId?.call(childId);
      final rendered = prompts();
      String? text;
      try {
        text = await _modelTransport(
          VirtualModelPrompt(
            config: modelConfig,
            modelId: id,
            messages: [
              {'role': 'system', 'content': rendered.system},
              {'role': 'user', 'content': rendered.user},
            ],
            tools: tools(),
            onToolCall: onToolCall(),
            requestId: childId,
          ),
        );
      } catch (_) {
        text = null;
        lastCode = 'modelFailed';
      }
      if (text != null) {
        final body = validate(text);
        if (body != null) return _Prepared.value(body);
        lastCode = 'invalidFormat';
      }
      if (_isCancelled(isCancelled)) {
        return const _Prepared.failure('cancelled');
      }
    }
    return _Prepared.failure(lastCode);
  }

  static bool _isCancelled(bool Function()? isCancelled) =>
      isCancelled?.call() ?? false;

  /// DEV failures are the fixed `Error500` result.
  VirtualToolOutcome _devFailure(String reason) =>
      VirtualToolOutcome.json(devSearchErrorBody(), ok: false, reason: reason);

  VirtualToolOutcome _customFailure(String tool, String code) =>
      VirtualToolOutcome.json(
        virtualToolError(tool: tool, code: code),
        ok: false,
        reason: code,
      );
}

/// Value or failure reason of a prepared answer.
class _Prepared {
  const _Prepared.value(this.value) : failure = null;

  const _Prepared.failure(this.failure) : value = null;

  final Map<String, dynamic>? value;
  final String? failure;
}

const Object _missingJson = Object();
