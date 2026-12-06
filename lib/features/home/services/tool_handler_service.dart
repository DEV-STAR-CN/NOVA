import '../../../core/models/usage_event.dart';
import '../../../utils/kelivo_file_uri.dart';
import '../../../core/services/api/request_image_context.dart';
import '../../../core/services/api/request_tool_declarations.dart';
import 'package:Kelivo/core/services/conversation_tool_permissions.dart';
import 'package:Kelivo/core/models/tool_permission_mode.dart';
import 'package:Kelivo/utils/mcp_structured_image.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import '../../../core/models/assistant.dart';
import '../../../core/models/memory_entry.dart';
import '../../../core/models/reasoning_request.dart';
import '../../../core/providers/assistant_provider.dart';
import '../../../core/providers/environment_provider.dart';
import '../../../core/providers/mcp_provider.dart';
import '../../../core/providers/memory_provider.dart';
import '../../../core/providers/memory_provider_v2.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/providers/tts_provider.dart';
import '../../../core/services/api/chat_api_service.dart';
import '../../../core/services/api/builtin_tools.dart' as native_tools;
import '../../../core/services/api/json_schema_utils.dart';
import '../../../core/services/model_spec/model_spec_resolver.dart';
import '../../../core/services/media/chat_image_generation_service.dart';
import '../../../core/services/media/media_generation_runner.dart';
import '../../../core/services/media/media_models.dart';
import '../../../core/services/chat/chat_service.dart';
import '../../../core/services/browser/browser_tools_service.dart';
import '../../../core/services/mcp/mcp_tool_service.dart';
import '../../../core/services/memory/memory_pipeline.dart';
import '../../../core/services/memory/memory_tools.dart';
import '../../../core/services/search/search_tool_service.dart';
import '../../../core/services/search/web_fetch_service.dart';
import '../../../core/services/search/web_fetch_tool_service.dart';
import '../../../core/services/tools/tool_schema_overrides.dart';
import '../../../core/models/tool_policy.dart';
import '../../../core/services/api/tool_request_policy.dart';
import '../../../core/services/api/tool_call_cancellation.dart';
import '../../../core/services/tools/virtual_tools/custom_test_tool.dart';
import '../../../core/services/tools/virtual_tools/dev_search_config.dart';
import '../../../core/services/tools/virtual_tools/virtual_tool_definitions.dart';
import '../../../core/services/tools/virtual_tools/virtual_tool_executor.dart';
import '../../../core/services/tools/virtual_tools/virtual_tool_state.dart';
import '../../../core/services/tools/view_image_tool.dart';
import '../../../core/services/skills/skills_service.dart';
import '../../../core/services/workspace/tool_run_registry.dart';
import '../../../core/services/workspace/workspace_runtime.dart';
import '../../../core/services/workspace/workspace_tools_service.dart';
import '../../../core/providers/workspace_provider.dart';
import 'ask_user_interaction_service.dart';
import 'background_execution.dart';
import 'built_in_tool_names.dart';
import 'local_tools_service.dart';
import 'tool_approval_service.dart';

/// 工具调用处理服务
///
/// 处理各类工具调用：
/// - MCP 工具
/// - Memory 工具 (§10)
/// - Search 工具
class ToolHandlerService {
  ToolHandlerService({required this.contextProvider});

  /// Build context (used for accessing providers)
  final BuildContext contextProvider;

  /// Names MCP servers must not take. An enabled tool availability probe adds
  /// its own read/write tools so an MCP tool cannot shadow them.
  static Set<String> _reservedToolNames(SettingsProvider? settings) {
    final probe = settings?.toolAvailabilityProbe;
    return {
      ...BuiltInToolNames.all,
      if (probe != null && probe.enabled) ...{
        probe.readToolName,
        probe.writeToolName,
      },
    };
  }

  /// Creation consumes generate_image results in the active tool round. The
  /// provider-managed image_generation route never uses a client receipt.
  static bool requiresInlineToolResult(String name) =>
      name == LocalToolNames.generateImage ||
      name == native_tools.BuiltInToolNames.imageGeneration;

  /// Whether [name] is served by the app's own @kelivo/fetch server.
  ///
  /// The route decides, so a user MCP server that happens to expose a tool
  /// named `kelivo_fetch` keeps working; without route information the name is
  /// the only evidence there is.
  static bool _isBuiltInFetchTool(String name, McpToolRouteSnapshot? routes) {
    if (name != ToolFetchClassifier.builtInFetchServerToolName) return false;
    if (routes == null) return true;
    return routes.isBuiltInRoute(name);
  }

  WorkspaceToolsService _workspaceTools() {
    try {
      final chat = contextProvider.read<ChatService>();
      final workspaces = contextProvider.read<WorkspaceProvider>();
      final skills = contextProvider.read<SkillsService?>();
      return WorkspaceToolsService(
        registry: contextProvider.read<ToolRunRegistry>(),
        runtimeProvider: contextProvider.read<WorkspaceRuntimeProvider>(),
        updateConversationExtras: chat.updateConversationExtras,
        readPermissionState: ConversationToolPermissions.forChat(chat).read,
        permissionChanges: chat,
        touchLastUsed: workspaces.touchLastUsed,
        onSkillRead: skills?.incrementUseCount,
        refreshSkills: skills?.rescan,
        isLinkedSkillEntrypoint: skills?.isLinkedEntrypointTarget,
        loadEnvironment: contextProvider
            .read<EnvironmentProvider?>()
            ?.loadExecutionConfig,
        isToolEnabled: (id, name) =>
            workspaces.byId(id)?.isToolEnabled(name) ?? false,
      );
    } catch (_) {
      return WorkspaceToolsService();
    }
  }

  // ============================================================================
  // Tool Schema Sanitization
  // ============================================================================

  // Match the model segment, including names such as databricks-gemini-3-pro.
  static final _geminiRelayId = RegExp(
    r'^gemini-|[-_:]gemini-\d',
    caseSensitive: false,
  );

  /// Sanitize/translate JSON Schema to each provider's accepted subset.
  ///
  /// Different providers (Google, OpenAI, Claude) have different requirements
  /// for tool parameter schemas. This method normalizes schemas to work across
  /// all providers.
  static Map<String, dynamic> sanitizeToolParametersForProvider(
    Map<String, dynamic> schema,
    ProviderKind kind, {
    String? upstreamModelId,
    String? upstreamModelFamily,
  }) {
    final native = kind == ProviderKind.google;
    final input = _deepCloneMap(schema);
    final resolved = resolveJsonSchemaRefs(input, preserveJsonSchema: !native);
    final family = upstreamModelFamily?.toLowerCase();
    final geminiRelay =
        kind == ProviderKind.openai &&
        (family == 'gemini' ||
            (family?.startsWith('gemini-') ?? false) ||
            _geminiRelayId.hasMatch(upstreamModelId?.split('/').last ?? ''));
    if (!native && !geminiRelay) return resolved;
    if (geminiRelay &&
        identical(input, resolved) &&
        hasJsonSchemaReferences(resolved)) {
      return resolved;
    }
    return _sanitizeGoogleNode(resolved, native: native, parameterRoot: true)
        as Map<String, dynamic>;
  }

  static dynamic _sanitizeGoogleNode(
    dynamic node, {
    required bool native,
    bool parameterRoot = false,
  }) {
    if (node is List) {
      return [
        for (final child in node) _sanitizeGoogleNode(child, native: native),
      ];
    }
    if (node is! Map) return node;

    final m = Map<String, dynamic>.from(node);
    // Function parameters themselves must remain an object on both transports.
    if (!parameterRoot) {
      final alternatives = geminiRequiredObjectAlternatives(m, native: native);
      if (alternatives != null) {
        return {
          'anyOf': [
            for (final option in alternatives)
              _sanitizeGoogleNode(option, native: native),
          ],
        };
      }
    }
    if (native) {
      // A wrapper can delegate to its selected branch. When other validation
      // keywords are present, they must be processed in their own scope.
      final selected = firstStandaloneGoogleBranch(m);
      if (selected != null) {
        return _sanitizeGoogleNode(
          selected,
          native: true,
          parameterRoot: parameterRoot,
        );
      }
      _simplifyNativeGoogleNode(m);
    }
    if (m['items'] is Map || m['items'] is List) {
      m['items'] = _sanitizeGoogleNode(m['items'], native: native);
    }
    if (m['properties'] is Map) {
      m['properties'] = <String, dynamic>{
        for (final entry in (m['properties'] as Map).entries)
          entry.key as String: _sanitizeGoogleNode(entry.value, native: native),
      };
    }
    if (!native) {
      for (final key in ['anyOf', 'oneOf', 'allOf']) {
        if (m[key] is List) m[key] = _sanitizeGoogleNode(m[key], native: false);
      }
    }
    return m;
  }

  static void _simplifyNativeGoogleNode(Map<String, dynamic> m) {
    // Remove $schema as it's not needed for tool definitions
    m.remove(r'$schema');

    // Google's native Schema does not have const.
    if (m.containsKey('const')) {
      final v = m['const'];
      if (v is String || v is num || v is bool) {
        m['enum'] = [v];
        // Keep the declared type in sync so a non-string const is not mistaken
        // for a string enum downstream.
        if (m['type'] == null) {
          if (v is bool) {
            m['type'] = 'boolean';
          } else if (v is int) {
            m['type'] = 'integer';
          } else if (v is num) {
            m['type'] = 'number';
          } else {
            m['type'] = 'string';
          }
        }
      }
      m.remove('const');
    }

    for (final key in jsonSchemaCompositionKeywords) {
      final variants = m.remove(key);
      if (variants is! List || variants.isEmpty || variants.first is! Map) {
        continue;
      }
      final first = Map<String, dynamic>.from(variants.first as Map);
      _simplifyNativeGoogleNode(first);
      m
        ..remove('type')
        ..remove('properties')
        ..remove('items')
        ..addAll(first);
    }

    // Google's native Schema needs a single type.
    final t = m['type'];
    if (t is List && t.isNotEmpty) {
      m['type'] = t.first.toString();
    }

    // Keep Google's existing conversion of tuple-form items.
    final items = m['items'];
    if (items is List && items.isNotEmpty) {
      m['items'] = items.first;
    }
    const allowed = {
      'type',
      'description',
      'properties',
      'required',
      'items',
      'enum',
      'pattern',
    };
    if (m['type'] != 'string' || m['pattern'] is! String) m.remove('pattern');
    m.removeWhere((k, v) => !allowed.contains(k));
  }

  static Map<String, dynamic> _deepCloneMap(Map<String, dynamic> input) {
    return jsonDecode(jsonEncode(input)) as Map<String, dynamic>;
  }

  static String _toolError({
    required String error,
    required String message,
    required String tool,
    String? instruction,
  }) {
    return jsonEncode({
      'type': 'tool_error',
      'error': error,
      'message': message,
      'tool': tool,
      if (instruction != null) 'instruction': instruction,
    });
  }

  // ============================================================================
  // Tool Definitions Builder
  // ============================================================================

  Future<McpToolRouteSnapshot> captureMcpToolRoutes(
    Assistant? assistant, {
    String? conversationId,
    bool discoverWorkspaceTools = false,
  }) async {
    final service = contextProvider.read<McpToolService>();
    final provider = contextProvider.read<McpProvider>();
    final assistants = contextProvider.read<AssistantProvider>();
    final reservedNames = _reservedToolNames(
      contextProvider.read<SettingsProvider?>(),
    );
    final conversation = conversationId == null
        ? null
        : contextProvider.read<ChatService>().getConversation(conversationId);
    if (discoverWorkspaceTools) {
      return service.prepareRoutesForAssistant(
        provider,
        assistants,
        assistantId: assistant?.id,
        conversation: conversation,
        reservedNames: reservedNames,
      );
    }
    return service.captureRoutesForAssistant(
      provider,
      assistants,
      assistantId: assistant?.id,
      conversation: conversation,
      reservedNames: reservedNames,
    );
  }

  /// Build tool definitions for API call.
  ///
  /// Returns a list of tool definitions including:
  /// - Search tool (if enabled and model supports tools)
  /// - Memory tools (if assistant has memory / past-recall enabled)
  /// - MCP tools (from the effective conversation or assistant selection)
  /// Whether the chat being generated is a throwaway one.
  ///
  /// Scheduled sends can target a different conversation from the visible one.
  bool _isTemporaryConversation(String? conversationId) {
    try {
      final chatService = contextProvider.read<ChatService>();
      return chatService.isTemporaryConversation(
        conversationId ?? chatService.currentConversationId,
      );
    } catch (_) {
      return false;
    }
  }

  List<Map<String, dynamic>> buildToolDefinitions(
    SettingsProvider settings,
    Assistant? assistant,
    String providerKey,
    String modelId,
    bool hasBuiltInSearch, {
    required bool Function(String providerKey, String modelId) isToolModel,
    McpToolRouteSnapshot? mcpRouteSnapshot,
    WorkspaceToolContext? workspaceContext,
    String? conversationId,
    ToolPolicySnapshot? toolPolicy,
  }) {
    final List<Map<String, dynamic>> toolDefs = <Map<String, dynamic>>[];
    final supportsTools = isToolModel(providerKey, modelId);
    final requestPolicy = toolPolicy ?? ToolPolicies.chat();
    final model = ModelSpecResolver.instance.resolve(
      settings.getProviderConfig(providerKey),
      modelId,
    );

    // Search tool (skip when Gemini built-in search is active, unless DEV search
    // overrides it)
    final devSearchActive = !requestPolicy.hostedSearchAllowed;
    if (supportsTools &&
        (devSearchActive ||
            (assistant?.searchEnabled == true && !hasBuiltInSearch))) {
      toolDefs.add(SearchToolService.getToolDefinition());
      if (requestPolicy.webFetchAllowed &&
          settings.webFetchMode != WebFetchMode.off &&
          !native_tools.BuiltInToolsHelper.isBuiltInFetchEnabled(
            cfg: settings.getProviderConfig(providerKey),
            modelId: modelId,
          )) {
        toolDefs.add(WebFetchToolService.getToolDefinition());
      }
    }

    // Memory tools (§10.1)
    if (settings.legacyMemoryMode) {
      if (assistant?.enableMemory == true && supportsTools) {
        toolDefs.addAll(
          MemoryTools.legacyDefinitions(settings.resolvedMemoryPromptLang),
        );
      }
    } else if (supportsTools && assistant != null) {
      toolDefs.addAll(
        MemoryTools.buildDefinitions(
          lang: settings.resolvedMemoryPromptLang,
          writeScope: assistant.memoryWriteScope,
          enableMemory: assistant.enableMemory,
          allowPastConversationRecall: assistant.allowPastConversationRecall,
          allowMemoryWrites: !_isTemporaryConversation(conversationId),
        ),
      );
    }

    // Local tools
    final imageModel =
        conversationId != null &&
            !_isTemporaryConversation(conversationId) &&
            supportsTools &&
            (assistant?.localToolIds.contains(LocalToolNames.generateImage) ??
                false)
        ? resolveDefaultImageModel(settings)
        : null;
    toolDefs.addAll(
      LocalToolsService.buildToolDefinitions(
        assistant: assistant,
        supportsTools: supportsTools,
        imageReferenceLimit: imageModel?.capabilities
            .referenceLimits(const {})
            .max,
        minimumImageReferences:
            imageModel?.capabilities.referenceLimits(const {}).min ?? 0,
      ).where(
        (definition) =>
            (definition['function'] as Map)['name'] !=
                BrowserToolsService.toolName ||
            (conversationId != null && requestPolicy.webFetchAllowed),
      ),
    );

    // Nova: custom test tools are declared like built-in ones; the DEV marker
    // lives in the UI only, never in the declaration the model receives.
    if (supportsTools) {
      for (final tool in enabledCustomTools(settings.customTestTools)) {
        toolDefs.add(buildCustomToolDefinition(tool));
      }
    }

    // MCP tools
    final mcpTools = _buildMcpToolDefinitions(
      settings: settings,
      assistant: assistant,
      providerKey: providerKey,
      model: model,
      supportsTools: supportsTools,
      mcpRouteSnapshot: mcpRouteSnapshot,
      conversationId: conversationId,
    );
    // Nova: page reading off removes the app's own fetch server only; every
    // other MCP server keeps its tools.
    toolDefs.addAll(
      requestPolicy.webFetchAllowed
          ? mcpTools
          : mcpTools.where(
              (tool) => !_isBuiltInFetchTool(
                (tool['function'] as Map?)?['name']?.toString() ?? '',
                mcpRouteSnapshot,
              ),
            ),
    );

    Map<String, dynamic>? workspaceImageViewer;
    if (supportsTools && workspaceContext != null) {
      for (final definition in _workspaceTools().buildToolDefinitions(
        workspaceContext,
      )) {
        final name = (definition['function'] as Map)['name'];
        if (name == ViewImageTool.workspaceName) {
          // The workspace path mode is folded into context_recall below.
          workspaceImageViewer = definition;
        } else {
          toolDefs.add(definition);
        }
      }
    }

    // Keep one candidate for images and tool results returned later in the
    // tool loop. Each outgoing request gates conversation recall independently
    // of file access, and a text-only model still gets the tool: it lists and
    // returns tool results, only without images.
    if (supportsTools &&
        (conversationId != null || workspaceImageViewer != null)) {
      final index = toolDefs.indexWhere(
        (tool) => ViewImageTool.matches(
          (tool['function'] as Map?)?['name']?.toString(),
        ),
      );
      if (index < 0) {
        toolDefs.add(ViewImageTool.withRecall(workspaceImageViewer));
      } else {
        toolDefs[index] = ViewImageTool.withRecall(toolDefs[index]);
      }
    }

    final overrides = settings.toolSchemaOverrides;
    final applied = overrides.isEmpty
        ? toolDefs
        : ToolSchemaOverrides.apply(toolDefs, overrides);
    final policy = BackgroundExecutionPolicy(
      enabled: settings.backgroundExecutionEnabled,
      defaultBackground: settings.defaultBackgroundExecution,
    );
    if (!policy.enabled) return applied;
    return [
      for (final definition in applied)
        if (definition['function'] case {
          'name': final String name,
        } when !requiresInlineToolResult(name))
          policy.injectParams([definition]).single
        else
          definition,
    ];
  }

  /// Build MCP tool definitions from connected servers.
  List<Map<String, dynamic>> _buildMcpToolDefinitions({
    required SettingsProvider settings,
    required Assistant? assistant,
    required String providerKey,
    required ResolvedModelSpec model,
    required bool supportsTools,
    McpToolRouteSnapshot? mcpRouteSnapshot,
    String? conversationId,
  }) {
    if (!supportsTools) return [];

    final mcp = contextProvider.read<McpProvider>();
    final toolSvc = contextProvider.read<McpToolService>();
    final tools = toolSvc.listAvailableToolsForAssistant(
      mcp,
      contextProvider.read<AssistantProvider>(),
      assistant?.id,
      conversation: conversationId == null
          ? null
          : contextProvider.read<ChatService>().getConversation(conversationId),
      routeSnapshot: mcpRouteSnapshot,
      reservedNames: _reservedToolNames(settings),
    );

    if (tools.isEmpty) return [];

    final providerCfg = settings.getProviderConfig(providerKey);
    final providerKind = ProviderConfig.classify(
      providerCfg.id,
      explicitType: providerCfg.providerType,
    );
    final upstreamId = model.spec.upstreamId;
    final catalog = model.catalog?.model;
    // A lookup can fall back to the display alias. Only use family metadata
    // from the model that will actually receive the tool declaration.
    final family =
        catalog != null &&
            catalog.id.split('/').last.toLowerCase() ==
                upstreamId.split('/').last.toLowerCase()
        ? catalog.family
        : null;

    return tools.map((t) {
      Map<String, dynamic> baseSchema;
      if (t.schema != null && t.schema!.isNotEmpty) {
        baseSchema = Map<String, dynamic>.from(t.schema!);
      } else {
        final props = <String, dynamic>{
          for (final p in t.params) p.name: {'type': (p.type ?? 'string')},
        };
        final required = [
          for (final p in t.params.where((e) => e.required)) p.name,
        ];
        baseSchema = {
          'type': 'object',
          'properties': props,
          if (required.isNotEmpty) 'required': required,
        };
      }
      final sanitized = sanitizeToolParametersForProvider(
        baseSchema,
        providerKind,
        upstreamModelId: upstreamId,
        upstreamModelFamily: family,
      );
      return {
        'type': 'function',
        'function': {
          'name': t.name,
          if ((t.description ?? '').isNotEmpty) 'description': t.description,
          'parameters': sanitized,
        },
      };
    }).toList();
  }

  // ============================================================================
  // Tool Call Handler
  // ============================================================================

  /// Build tool call handler function.
  ///
  /// Returns a function that handles tool calls by name and arguments.
  /// Supports:
  /// - Search tool calls
  /// - Memory tool calls (§10)
  /// - MCP tool calls
  ToolCallHandler? buildToolCallHandler(
    SettingsProvider settings,
    Assistant? assistant, {
    ToolApprovalService? approvalService,
    AskUserInteractionService? askUserService,
    String? conversationId,
    McpToolRouteSnapshot? mcpRouteSnapshot,
    WorkspaceToolContext? workspaceContext,
    BackgroundExecutionTurnState? backgroundTurnState,
    Future<void> Function(BackgroundToolOutcome outcome)? onBackgroundCompleted,
    ToolPolicySnapshot? toolPolicy,
    DevSearchConfig? devSearch,
  }) {
    final mcp = contextProvider.read<McpProvider>();
    final toolSvc = contextProvider.read<McpToolService>();
    // Capture AssistantProvider reference before async gap to avoid
    // use_build_context_synchronously warning
    final assistantProvider = contextProvider.read<AssistantProvider>();
    ChatService? permissionChat;
    try {
      permissionChat = contextProvider.read<ChatService>();
    } catch (_) {}
    final runner = contextProvider.read<MediaGenerationRunner?>();
    final imageGeneration = runner == null || permissionChat == null
        ? null
        : ChatImageGenerationService(
            runner: runner,
            chat: permissionChat,
            settings: settings,
          );
    final imageCalls = <(String, String), Future<ClientToolResult>>{};
    final reservedNames = _reservedToolNames(settings);
    final routes =
        mcpRouteSnapshot ??
        toolSvc.captureRoutesForAssistant(
          mcp,
          assistantProvider,
          assistantId: assistant?.id,
          conversation: conversationId == null
              ? null
              : permissionChat?.getConversation(conversationId),
          reservedNames: reservedNames,
        );

    String approvalIdFor(String name, String? toolCallId) {
      final trimmed = toolCallId?.trim();
      if (trimmed != null && trimmed.isNotEmpty) return trimmed;
      return '${name}_${DateTime.now().microsecondsSinceEpoch}';
    }

    ToolCallPermission permissionFor(String name, String? toolCallId) =>
        ToolCallPermission(
          toolName: name,
          toolCallId: approvalIdFor(name, toolCallId),
          conversationId: conversationId,
          assistantId: assistant?.id,
          approvals: approvalService,
          stateChanges: permissionChat,
          readState: () => permissionChat != null && conversationId != null
              ? ConversationToolPermissions.forChat(
                  permissionChat,
                ).read(conversationId)
              : ToolPermissionState(assistantId: assistant?.id),
        );
    bool mcpNeedsApproval(String name) => toolSvc.toolNeedsApprovalForAssistant(
      mcp,
      assistantProvider,
      assistantId: assistant?.id,
      conversation: conversationId == null
          ? null
          : permissionChat?.getConversation(conversationId),
      toolName: name,
      routeSnapshot: routes,
      reservedNames: reservedNames,
    );

    Future<Object?> approveAndExecuteMcp(
      String name,
      Map<String, dynamic> args,
      ToolCallPermission permission, {
      required bool detached,
    }) async {
      void checkEnabled() {
        if (!toolSvc.isToolEnabledForAssistant(
          mcp,
          assistantProvider,
          assistantId: assistant?.id,
          conversation: conversationId == null
              ? null
              : permissionChat?.getConversation(conversationId),
          toolName: name,
          routeSnapshot: routes,
        )) {
          throw const ToolPermissionException(
            'tool_disabled',
            'This MCP tool is disabled',
          );
        }
      }

      void checkDetachedApproval() {
        if (detached && mcpNeedsApproval(name)) {
          throw const ToolPermissionException(
            'approval_required',
            'The tool now needs approval. Run it in the foreground.',
          );
        }
      }

      checkEnabled();
      checkDetachedApproval();
      final needed = mcpNeedsApproval(name);
      await permission.authorize(needed: needed, arguments: args);
      checkEnabled();
      checkDetachedApproval();
      if (!needed && mcpNeedsApproval(name)) {
        await permission.authorize(needed: true, arguments: args);
        checkEnabled();
      }
      return toolSvc.callToolForAssistant(
        mcp,
        assistantProvider,
        assistantId: assistant?.id,
        conversation: conversationId == null
            ? null
            : permissionChat?.getConversation(conversationId),
        checkPermission: () {
          checkDetachedApproval();
          permission.checkAuthorized();
        },
        readConversation: () => conversationId == null
            ? null
            : permissionChat?.getConversation(conversationId),
        toolName: name,
        arguments: args,
        routeSnapshot: routes,
        reservedNames: reservedNames,
      );
    }

    final workspaceTools = workspaceContext == null ? null : _workspaceTools();
    final askUserEnabled =
        assistant?.localToolIds.contains(LocalToolNames.askUser) ?? false;
    // Nova: one snapshot for the whole generation, so a settings change cannot
    // turn a capability back on halfway through a tool loop.
    final requestPolicy = toolPolicy ?? ToolPolicies.chat();
    // Nova: a DEV search selected for this generation replaces the real search
    // behind the native `search_web` declaration (same name, description and
    // schema; nothing about DEV reaches the model). The config comes from the
    // generation snapshot, never from the live setting.
    final devSearchConfig = devSearch;
    final devSearchActive = devSearchConfig != null;
    // One admission state per generation: a batch may search once, a later
    // assistant response may search again, and results accumulate across them.
    final devSearchState = VirtualToolRoundState();
    List<Map<String, dynamic>> devSearchResults =
        const <Map<String, dynamic>>[];
    var devSearchRequestSerial = 0;

    Object? blockedFetch(String name) => _toolError(
      error: 'tool_disabled',
      message: 'Reading web pages is turned off.',
      tool: name,
    );

    return (name, rawArgs, {toolCallId}) async {
      // A stale model call must not enter the MCP or background dispatch.
      if (name == LocalToolNames.imageGenerate) {
        return ClientToolResult(
          _toolError(
            error: 'tool_disabled',
            message: 'This built-in tool is unavailable for this request.',
            tool: name,
          ),
          metadata: {'toolPermissionError': 'tool_disabled'},
        );
      }
      final policy = BackgroundExecutionPolicy(
        enabled: settings.backgroundExecutionEnabled,
        defaultBackground: settings.defaultBackgroundExecution,
      );
      final backgroundEligible =
          policy.appliesTo(name) && !requiresInlineToolResult(name);
      final args = policy.enabled ? policy.stripParams(rawArgs) : rawArgs;
      bool? flag(String key) {
        final value = rawArgs[key];
        return value is bool ? value : null;
      }

      final needsLocalApproval = LocalToolNames.requiresUserApproval.contains(
        name,
      );
      final isMcp = routes.containsExposedName(name);
      final approvalRequired =
          needsLocalApproval ||
          (isMcp && mcpNeedsApproval(name)) ||
          (workspaceContext != null &&
              WorkspaceToolsService.toolNames.contains(name));

      var background = backgroundEligible && !approvalRequired
          ? policy.decide(
              wakeUp: flag(BackgroundExecutionPolicy.wakeUpParam),
              foreground: flag(BackgroundExecutionPolicy.foregroundParam),
            )
          : null;
      if (background != null &&
          (background.background || !background.wake) &&
          (name == MemoryTools.memoryEdit ||
              name == MemoryTools.memoryDelete) &&
          (assistant == null ||
              !assistant.enableMemory ||
              settings.legacyMemoryMode ||
              (permissionChat?.isTemporaryConversation(conversationId) ??
                  false) ||
              await _memoryWriteNeedsForeground(name, args, assistant.id))) {
        background = null;
      }
      final permission = permissionFor(name, toolCallId);
      Future<Object?> execute({required bool detached}) async {
        try {
          if (name == LocalToolNames.generateImage) {
            final imageContext = RequestImageContext.current;
            final declarations = RequestToolDeclarations.current;
            bool enabled() =>
                assistant != null &&
                (assistantProvider
                        .getById(assistant.id)
                        ?.localToolIds
                        .contains(name) ??
                    false);
            if (imageGeneration == null ||
                imageContext == null ||
                conversationId == null ||
                !enabled() ||
                (declarations != null &&
                    declarations.advertisedName(name) == null)) {
              return ChatImageGenerationService.error(
                'The image generation tool is unavailable.',
              );
            }
            Future<ClientToolResult> run() => imageGeneration.run(
              args,
              conversationId: conversationId,
              context: imageContext,
              enabled: enabled,
              toolCallId: toolCallId,
            );
            final id = toolCallId;
            return id == null || id.isEmpty
                ? await run()
                : await imageCalls.putIfAbsent((
                    imageContext.targetMessageId,
                    id,
                  ), run);
          }
          final itemId = args['item_id'] ?? args['image_id'];
          final candidateHandle = ViewImageTool.matches(name)
              ? ViewImageTool.imageIdFromPath(args['path'])
              : null;
          final handleInPath =
              candidateHandle != null &&
                  RequestImageContext.current?.isGeneratedHandle(
                        candidateHandle,
                      ) ==
                      true
              ? candidateHandle
              : null;
          if (ViewImageTool.matches(name) &&
              (itemId != null ||
                  args['path'] == null ||
                  handleInPath != null)) {
            if (args['path'] != null && itemId != null) {
              return _toolError(
                error: 'invalid_arguments',
                message: 'Supply either item_id or path, never both.',
                tool: name,
              );
            }
            final imageContext = RequestImageContext.current;
            final chat = permissionChat;
            if (imageContext == null ||
                conversationId == null ||
                chat == null) {
              return const ClientToolResult(
                'Context recall is unavailable in the current conversation.',
              );
            }
            final imageSettings = await chat.imageContextSettings(
              conversationId,
            );
            final allowed = await chat.imageContextHistory(
              conversationId,
              throughMessageId: imageContext.targetMessageId,
            );
            final currentAssistant = assistant == null
                ? null
                : assistantProvider.getById(assistant.id);
            final handle = (itemId ?? handleInPath ?? '').toString();
            final result = imageContext.readImage(
              handle,
              allowHistory:
                  currentAssistant?.enableContextRecall == true ||
                  imageSettings.allowRecall,
              allowedMessages: allowed.map((m) => m.id).toSet(),
              excluded: imageSettings.excluded,
              offset: args['offset'] is int ? args['offset'] as int : 0,
            );
            final source = mcpResultImageUris(
              readMcpResultMetadata(result.metadata),
            ).firstOrNull;
            if (source != null &&
                KelivoFileUri.generationImageItemId(source) != null &&
                (await chat.chatRepositoryOrNull?.mediaRepository.ownsImage(
                          source,
                        ) !=
                        true ||
                    await imageContext.localAttachmentPath(handle) == null)) {
              return const ClientToolResult(
                'This image was removed from Creation and is no longer available.',
              );
            }
            return result;
          }
          if (ViewImageTool.matches(name) && args['path'] != null) {
            // The workspace file viewer is folded into this tool's path mode.
            if (workspaceContext == null || workspaceTools == null) {
              return _toolError(
                error: 'tool_disabled',
                message:
                    'File viewing requires an enabled workspace image viewer.',
                tool: name,
              );
            }
            return await workspaceTools.handle(
              workspaceContext,
              ViewImageTool.workspaceName,
              args,
              toolCallId: toolCallId ?? '',
              approvalService: approvalService,
              conversationId: conversationId,
            );
          }
          if (name == BrowserToolsService.toolName) {
            if (!requestPolicy.webFetchAllowed) return blockedFetch(name);
            final current = assistant == null
                ? null
                : assistantProvider.getById(assistant.id);
            if (current == null ||
                !current.localToolIds.contains(LocalToolNames.browser) ||
                conversationId == null) {
              return _toolError(
                error: 'permission_denied',
                message:
                    'Browser control is disabled for this assistant or conversation.',
                tool: name,
              );
            }
            return await BrowserToolsService().handle(
              conversationId,
              args,
              capturePreview: settings.showBrowserPageCards,
              temporary: _isTemporaryConversation(conversationId),
            );
          }
          if (workspaceContext != null &&
              workspaceTools != null &&
              WorkspaceToolsService.toolNames.contains(name)) {
            return await workspaceTools.handle(
              workspaceContext,
              name,
              args,
              toolCallId: toolCallId ?? '',
              approvalService: approvalService,
              conversationId: conversationId,
            );
          }

          if (routes.containsExposedName(name)) {
            if (!requestPolicy.webFetchAllowed &&
                _isBuiltInFetchTool(name, routes)) {
              return blockedFetch(name);
            }
            return await approveAndExecuteMcp(
              name,
              args,
              permission,
              detached: detached,
            );
          }

          // Nova: a declared custom test tool runs its prepared result; it is
          // unrelated to the DEV search and never touches the network alone.
          final customTools = settings.customTestTools
              .where(
                (tool) =>
                    tool.enabled &&
                    tool.name == name &&
                    tool.validate() == null,
              )
              .toList(growable: false);
          if (customTools.isNotEmpty) {
            return await _runCustomTestTool(
              settings: settings,
              tool: customTools.first,
              arguments: args,
              conversationId: conversationId,
              requestSerial: devSearchRequestSerial++,
              results: devSearchResults,
            );
          }

          // Search tool
          if (name == SearchToolService.toolName &&
              (devSearchActive || assistant?.searchEnabled == true)) {
            if (devSearchActive) {
              // Nova: the per-response limit exists only while the DEV search
              // has no network; with the network switch on every call runs.
              final batchId =
                  RequestToolDeclarations.current?.searchBatchId ?? '';
              return await _runDevSearch(
                settings: settings,
                config: devSearchConfig,
                arguments: args,
                conversationId: conversationId,
                state: devSearchConfig.networkSearchEnabled
                    ? null
                    : devSearchState,
                batchId: batchId,
                results: devSearchResults,
                requestSerial: devSearchRequestSerial++,
                onResults: (items) => devSearchResults = items,
              );
            }
            // Nova: one response may run one search. The claim is never
            // released, so a failed first search still keeps its siblings busy;
            // the next generation gets a fresh batch.
            if (requestPolicy.searchBatchLimited &&
                RequestToolDeclarations.current?.claimSearchBatch() == false) {
              return _toolError(
                error: 'tool_busy',
                message:
                    'Only one search runs in an assistant response. Call it again in a later turn.',
                tool: name,
              );
            }
            final q = (args['query'] ?? '').toString();
            return await SearchToolService.executeSearch(q, settings);
          }
          if (name == WebFetchToolService.toolName &&
              assistant?.searchEnabled == true) {
            if (!requestPolicy.webFetchAllowed) return blockedFetch(name);
            return await WebFetchToolService.executeFetch(args, settings);
          }

          // Memory tools
          final memoryResult = await _handleMemoryToolCall(
            name,
            args,
            assistant,
            conversationId: conversationId,
            toolCallId: toolCallId,
            approvalService: approvalService,
            detached: detached,
          );
          if (memoryResult != null) {
            return memoryResult;
          }

          // Full access skips only the ordinary execution prompt.
          if (needsLocalApproval) {
            final current = assistant == null
                ? null
                : assistantProvider.getById(assistant.id);
            if (current == null || !current.localToolIds.contains(name)) {
              return _toolError(
                error: 'tool_disabled',
                message: 'This tool is disabled',
                tool: name,
              );
            }
            await permission.authorize(needed: true, arguments: args);
            final latest = assistantProvider.getById(current.id);
            if (latest == null || !latest.localToolIds.contains(name)) {
              return _toolError(
                error: 'tool_disabled',
                message: 'This tool is disabled',
                tool: name,
              );
            }
          }

          // Re-read phone-control permission on every call so disabling it also
          // stops a tool loop that was built with an older assistant snapshot.
          if (name == LocalToolNames.phoneControl) {
            final current = assistant == null
                ? null
                : assistantProvider.getById(assistant.id);
            if (current == null || !current.localToolIds.contains(name)) {
              return _toolError(
                error: 'permission_denied',
                message: 'Phone control is disabled for this assistant.',
                tool: name,
              );
            }
          }

          // Local tools
          final localResult = await LocalToolsService.tryHandleToolCall(
            name,
            args,
            assistant,
            onSpeakText: (text) async {
              final tts = contextProvider.read<TtsProvider>();
              if (!tts.isAvailable) {
                throw StateError('Text-to-speech is unavailable.');
              }
              unawaited(
                tts.speak(text).catchError((Object error, StackTrace stack) {
                  FlutterError.reportError(
                    FlutterErrorDetails(
                      exception: error,
                      stack: stack,
                      library: 'Kelivo local tools',
                      context: ErrorDescription('while playing text-to-speech'),
                    ),
                  );
                }),
              );
            },
          );
          if (localResult != null) {
            return localResult;
          }

          if (name == LocalToolNames.askUser && askUserEnabled) {
            if (askUserService == null) {
              return _toolError(
                error: 'ask_user_unavailable',
                message: 'Ask user interaction service is unavailable.',
                tool: name,
              );
            }
            try {
              final result = await askUserService.requestAnswer(
                toolCallId: (toolCallId?.trim().isNotEmpty == true)
                    ? toolCallId!.trim()
                    : '${name}_${DateTime.now().microsecondsSinceEpoch}',
                arguments: args,
                conversationId: conversationId,
              );
              return result.toJsonString();
            } on AskUserInvalidRequestException catch (e) {
              return _toolError(
                error: 'invalid_ask_user_request',
                message: e.message,
                tool: name,
              );
            }
          }

          if (BuiltInToolNames.functions.contains(name)) {
            throw const ToolPermissionException(
              'tool_disabled',
              'This built-in tool is unavailable for this request.',
            );
          }

          final retryName = name == 'ask_user_input' && askUserEnabled
              ? RequestToolDeclarations.current?.advertisedName(
                  LocalToolNames.askUser,
                )
              : null;
          return _toolError(
            error: 'unknown_tool',
            message: 'Unknown tool name.',
            tool: name,
            instruction: retryName == null
                ? null
                : 'Retry using the full tool name `$retryName`.',
          );
        } on ToolPermissionException catch (e) {
          permission.byFullAccess = false;
          return ClientToolResult(
            _toolError(error: e.code, message: e.message, tool: name),
            metadata: {'toolPermissionError': e.code},
          );
        } catch (e) {
          // Catch unexpected exceptions and return error JSON to LLM
          // This prevents tool failures from terminating the chat flow
          return _toolError(
            error: 'execution_error',
            message: e.toString(),
            tool: name,
            instruction:
                'The tool execution failed unexpectedly. You may try again with different parameters or inform the user about the issue.',
          );
        }
      }

      final decision = background;
      if (decision != null && decision.background) {
        return await runWithBackgroundExecution(
          run: () async {
            final client = ClientToolResult.fromHandler(
              await execute(detached: true),
            );
            if (!permission.byFullAccess) return client;
            return ClientToolResult(
              client.content,
              metadata: {...?client.metadata, 'toolPermission': 'fullAccess'},
            );
          },
          decision: decision,
          toolName: name,
          conversationId: conversationId ?? '',
          toolArgs: args,
          toolCallId: toolCallId,
          turnState: backgroundTurnState,
          onCompleted: onBackgroundCompleted,
        );
      }

      final result = await execute(detached: false);
      if (decision != null) {
        backgroundTurnState?.noteForeground(wake: decision.wake);
      } else if (policy.enabled) {
        // A forced-foreground call (approval prompt, ask_user, image viewer)
        // still continues the turn, so it must not let a neighboring no-wake
        // call end it.
        backgroundTurnState?.noteForeground(wake: true);
      }
      if (!permission.byFullAccess) return result;
      final client = ClientToolResult.fromHandler(result);
      return ClientToolResult(
        client.content,
        metadata: {...?client.metadata, 'toolPermission': 'fullAccess'},
      );
    };
  }

  Future<bool> _memoryWriteNeedsForeground(
    String name,
    Map<String, dynamic> args,
    String assistantId,
  ) async {
    final id = (args['id'] ?? '').toString().trim();
    if (id.isEmpty ||
        (name == MemoryTools.memoryEdit &&
            (args['content'] ?? '').toString().trim().isEmpty)) {
      return true;
    }
    try {
      final entries = await contextProvider
          .read<MemoryProviderV2>()
          .chatRepository
          .memoriesByIds([id]);
      final entry = entries.firstOrNull;
      // Match MemoryTools' target lookup. Delete accepts archived entries too.
      if (entry == null ||
          (name == MemoryTools.memoryEdit &&
              entry.status != MemoryStatus.active) ||
          (entry.scope != MemoryScope.global &&
              entry.assistantId != assistantId)) {
        return true;
      }
      return entry.locked;
    } catch (_) {
      // Let the normal foreground handler report lookup and provider errors.
      return true;
    }
  }

  /// Runs one custom test tool call.
  Future<String> _runCustomTestTool({
    required SettingsProvider settings,
    required CustomTestTool tool,
    required Map<String, dynamic> arguments,
    required String? conversationId,
    required int requestSerial,
    required List<Map<String, dynamic>> results,
  }) async {
    final providerKey = (tool.modelProviderKey ?? '').trim();
    final modelConfig = providerKey.isEmpty
        ? null
        : settings.getProviderConfig(providerKey);
    final requestId =
        'dev-tool:${conversationId ?? 'no-conversation'}:$requestSerial';
    final cancellation = ToolCallCancellation.current;
    final childRequestIds = <String>{};
    final unregister = cancellation?.onCancel(() {
      ChatApiService.cancelRequest(requestId);
      for (final id in childRequestIds) {
        ChatApiService.cancelRequest(id);
      }
    });
    try {
      final outcome = await VirtualToolExecutor().runCustomTool(
        VirtualCustomToolRequest(
          tool: tool,
          arguments: arguments,
          modelConfig: modelConfig,
          roundResults: results,
          isCancelled: () => cancellation?.isCancelled() ?? false,
          requestId: requestId,
          onChildRequestId: (id) {
            if (id.trim().isEmpty) return;
            childRequestIds.add(id);
            if (cancellation?.isCancelled() ?? false) {
              ChatApiService.cancelRequest(id);
            }
          },
        ),
      );
      return outcome.content;
    } finally {
      unregister?.call();
    }
  }

  /// Runs one DEV search call behind the native `search_web` declaration.
  ///
  /// The child model request gets its own id: the parent generation's request
  /// id is the conversation id, and reusing it here would cancel the parent's
  /// HTTP request. The child is cancelled together with the parent tool call.
  Future<String> _runDevSearch({
    required SettingsProvider settings,
    required DevSearchConfig config,
    required Map<String, dynamic> arguments,
    required String? conversationId,
    required VirtualToolRoundState? state,
    required String batchId,
    required List<Map<String, dynamic>> results,
    required int requestSerial,
    required void Function(List<Map<String, dynamic>>) onResults,
  }) async {
    final providerKey = (config.modelProviderKey ?? '').trim();
    final modelConfig = providerKey.isEmpty
        ? null
        : settings.getProviderConfig(providerKey);
    // The child model calls derive their ids from this one, so it must not be
    // the conversation id (which the parent request registers itself under).
    final requestId =
        'dev-search:${conversationId ?? 'no-conversation'}:$requestSerial';
    final cancellation = ToolCallCancellation.current;
    final childRequestIds = <String>{};
    void cancelAll() {
      ChatApiService.cancelRequest(requestId);
      for (final id in childRequestIds) {
        ChatApiService.cancelRequest(id);
      }
    }

    final unregister = cancellation?.onCancel(cancelAll);
    try {
      final outcome = await VirtualToolExecutor().runDevSearch(
        VirtualDevSearchRequest(
          config: config,
          arguments: arguments,
          services: settings.searchServices,
          commonOptions: settings.searchCommonOptions,
          locale: settings.effectiveLocale,
          modelConfig: modelConfig,
          state: state,
          batchId: batchId,
          roundResults: results,
          isCancelled: () => cancellation?.isCancelled() ?? false,
          requestId: requestId,
          // A child announced after the parent was cancelled is cancelled at
          // once instead of running to completion.
          onChildRequestId: (id) {
            if (id.trim().isEmpty) return;
            childRequestIds.add(id);
            if (cancellation?.isCancelled() ?? false) {
              ChatApiService.cancelRequest(id);
            }
          },
        ),
      );
      onResults(
        state == null ? results : List<Map<String, dynamic>>.of(state.results),
      );
      return outcome.content;
    } finally {
      unregister?.call();
    }
  }

  /// Handle memory tool calls (§10).
  ///
  /// Returns null if the tool is not a memory tool or the relevant gate is off.
  Future<String?> _handleMemoryToolCall(
    String name,
    Map<String, dynamic> args,
    Assistant? assistant, {
    String? conversationId,
    String? toolCallId,
    ToolApprovalService? approvalService,
    required bool detached,
  }) async {
    final settings = contextProvider.read<SettingsProvider>();
    if (settings.legacyMemoryMode) {
      if (MemoryTools.allToolNames.contains(name)) return null;
      return _handleLegacyMemoryToolCall(name, args, assistant);
    }

    if (assistant == null) return null;
    if (!MemoryTools.allToolNames.contains(name)) return null;

    final memoryV2 = contextProvider.read<MemoryProviderV2>();
    ChatService? chatService;
    try {
      chatService = contextProvider.read<ChatService>();
    } catch (_) {
      chatService = null;
    }

    MemoryPipelineService? pipeline;
    try {
      pipeline = contextProvider.read<MemoryPipelineService>();
    } catch (_) {
      pipeline = null;
    }

    Future<String> Function(String prompt)? memoryLlmCall;
    final provKey = settings.memoryModelProvider;
    final mdlId = settings.memoryModelId;
    if (provKey != null && mdlId != null) {
      final cfg = settings.getProviderConfig(provKey);
      final reasoning = settings.memoryModelThinkingEnabled
          ? (assistant.reasoning ?? ReasoningRequest.auto)
          : ReasoningRequest.off;
      memoryLlmCall = (prompt) => ChatApiService.generateText(
        attribution: UsageAttribution(
          UsagePurpose.memory,
          conversationId: conversationId,
          assistantId: assistant.id,
        ),
        conversationId: conversationId,
        config: cfg,
        modelId: mdlId,
        prompt: prompt,
        reasoning: reasoning,
      );
    }

    final temporary =
        chatService?.isTemporaryConversation(conversationId) ?? false;
    return MemoryTools.handle(
      name: name,
      args: args,
      assistant: assistant,
      repository: memoryV2.repository,
      chatRepository: memoryV2.chatRepository,
      chatService: chatService,
      conversationId: conversationId,
      // Reload without changing which assistants the open memory UI is showing.
      onMutated: memoryV2.reloadCurrentScope,
      smartAdd: pipeline?.smartAdd,
      promptLang: settings.resolvedMemoryPromptLang,
      memoryLlmCall: memoryLlmCall,
      smartAddPromptZh: settings.memorySmartAddPromptZh,
      smartAddPromptEn: settings.memorySmartAddPromptEn,
      // Temporary chats are discarded on exit; their tool traces must not linger.
      traceRecorder: temporary ? null : pipeline?.traceRecorder,
      conversationTitle: conversationId == null
          ? null
          : chatService?.getConversation(conversationId)?.title,
      // A memory may have been locked since the detach decision.
      lockApproval: detached
          ? null
          : (request) => _requestMemoryLockApproval(
              request,
              toolName: name,
              arguments: args,
              assistantId: assistant.id,
              conversationId: conversationId,
              toolCallId: toolCallId,
              approvalService: approvalService,
            ),
    );
  }

  /// Suspend a locked-memory write until the user decides in the chat card.
  Future<MemoryLockDecision> _requestMemoryLockApproval(
    MemoryLockApprovalRequest request, {
    required String toolName,
    required Map<String, dynamic> arguments,
    required String assistantId,
    String? conversationId,
    String? toolCallId,
    ToolApprovalService? approvalService,
  }) async {
    if (approvalService == null) return MemoryLockDecision.denied;
    final trimmed = toolCallId?.trim();
    try {
      final result = await approvalService.requestMemoryLockApproval(
        toolCallId: trimmed != null && trimmed.isNotEmpty
            ? trimmed
            : '${toolName}_${DateTime.now().microsecondsSinceEpoch}',
        toolName: toolName,
        arguments: arguments,
        conversationId: conversationId,
        assistantId: assistantId,
        memoryLock: request,
      );
      return result.approved
          ? MemoryLockDecision.approved
          : MemoryLockDecision.denied;
    } catch (_) {
      return MemoryLockDecision.denied;
    }
  }

  /// Handle legacy create/edit/delete_memory calls via [MemoryProvider].
  ///
  /// Returns null if memory is disabled or [name] is not a legacy memory tool.
  Future<String?> _handleLegacyMemoryToolCall(
    String name,
    Map<String, dynamic> args,
    Assistant? assistant,
  ) async {
    if (assistant?.enableMemory != true) return null;
    if (name != 'create_memory' &&
        name != 'edit_memory' &&
        name != 'delete_memory') {
      return null;
    }

    try {
      final mp = contextProvider.read<MemoryProvider>();

      if (name == 'create_memory') {
        final content = (args['content'] ?? '').toString();
        if (content.isEmpty) {
          return _toolError(
            error: 'invalid_memory_content',
            message: 'Memory content must not be empty.',
            tool: name,
          );
        }
        final m = await mp.add(assistantId: assistant!.id, content: content);
        return m.content;
      } else if (name == 'edit_memory') {
        final id = (args['id'] as num?)?.toInt() ?? -1;
        final content = (args['content'] ?? '').toString();
        if (id <= 0) {
          return _toolError(
            error: 'invalid_memory_id',
            message: 'Memory id must be a positive integer.',
            tool: name,
          );
        }
        if (content.isEmpty) {
          return _toolError(
            error: 'invalid_memory_content',
            message: 'Memory content must not be empty.',
            tool: name,
          );
        }
        final m = await mp.update(id: id, content: content);
        if (m == null) {
          return _toolError(
            error: 'memory_not_found',
            message: 'No memory record was found for id $id.',
            tool: name,
            instruction:
                'Use the available memory records shown in context, or create a new memory instead of editing a missing one.',
          );
        }
        return m.content;
      } else if (name == 'delete_memory') {
        final id = (args['id'] as num?)?.toInt() ?? -1;
        if (id <= 0) {
          return _toolError(
            error: 'invalid_memory_id',
            message: 'Memory id must be a positive integer.',
            tool: name,
          );
        }
        final ok = await mp.delete(id: id);
        if (!ok) {
          return _toolError(
            error: 'memory_not_found',
            message: 'No memory record was found for id $id.',
            tool: name,
            instruction:
                'Use the available memory records shown in context, or skip deleting a missing memory.',
          );
        }
        return 'deleted';
      }
    } catch (e) {
      return _toolError(
        error: 'memory_execution_error',
        message: e.toString(),
        tool: name,
        instruction:
            'The memory tool failed. Retry only after correcting the parameters, or inform the user about the issue.',
      );
    }

    return null;
  }
}
