import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/models/tool_availability_probe_config.dart';
import '../../../core/providers/assistant_provider.dart';
import '../../../core/providers/mcp_provider.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/services/chat/chat_service.dart';
import '../../../core/services/mcp/mcp_tool_service.dart';
import '../../../core/services/search/search_service.dart';
import '../../../core/services/tools/virtual_tools/custom_test_tool.dart';
import '../../../core/services/tools/virtual_tools/dev_search_config.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../home/services/built_in_tool_names.dart';
import '../../../shared/widgets/ios_form_text_field.dart';
import '../../../shared/widgets/ios_settings_rows.dart';
import '../../../shared/widgets/ios_switch.dart';
import '../../../shared/widgets/ios_tile_button.dart';
import '../../../shared/widgets/option_sheet.dart';
import '../../../shared/widgets/segmented_tabs.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../model/widgets/model_select_sheet.dart';
import '../services/debug_conversation_factory.dart';
import '../utils/dev_tool_conflicts.dart';
import '../widgets/dev_tool_preview_dialog.dart';
import 'custom_test_tool_editor_page.dart';
import '../../../theme/app_font_weights.dart';

class DebugPage extends StatefulWidget {
  const DebugPage({super.key});

  @override
  State<DebugPage> createState() => _DebugPageState();
}

@visibleForTesting
const debugCreateOversizedConversationButtonKey = Key(
  'debug_create_oversized_conversation_button',
);

@visibleForTesting
const debugCreateManyMessagesConversationButtonKey = Key(
  'debug_create_many_messages_conversation_button',
);

@visibleForTesting
const debugCreateDailyMixedMarkdownConversationButtonKey = Key(
  'debug_create_daily_mixed_markdown_conversation_button',
);

@visibleForTesting
const debugCreateLongReasoningConversationButtonKey = Key(
  'debug_create_long_reasoning_conversation_button',
);

/// Switch row that turns the tool availability probe on.
@visibleForTesting
const debugProbeSwitchKey = Key('debug_probe_switch');

/// Field naming the probe tool that returns the packed conversation.
@visibleForTesting
const debugProbeReadToolNameFieldKey = Key('debug_probe_read_tool_name_field');

/// Field naming the probe tool that receives the final answer.
@visibleForTesting
const debugProbeWriteToolNameFieldKey = Key(
  'debug_probe_write_tool_name_field',
);

/// XML/JSON segments of the packed conversation encoding.
@visibleForTesting
const debugProbePackFormatTabsKey = Key('debug_probe_pack_format_tabs');

/// Switch row that turns the DEV search tool on.
@visibleForTesting
const debugDevSearchSwitchKey = Key('debug_dev_search_switch');

/// Opt-in network switch of the DEV search tool.
@visibleForTesting
const debugDevSearchNetworkSwitchKey = Key('debug_dev_search_network_switch');

/// JSON / natural-language choice of the DEV search answer.
@visibleForTesting
const debugDevSearchFormatTabsKey = Key('debug_dev_search_format_tabs');

/// Row opening the model picker of the DEV search tool.
@visibleForTesting
const debugDevSearchModelRowKey = Key('debug_dev_search_model_row');

/// Row opening the preferred-engine picker of the DEV search tool.
@visibleForTesting
const debugDevSearchEngineRowKey = Key('debug_dev_search_engine_row');

@visibleForTesting
const debugDevSearchSystemTemplateFieldKey = Key(
  'debug_dev_search_system_template',
);

@visibleForTesting
const debugDevSearchUserTemplateFieldKey = Key(
  'debug_dev_search_user_template',
);

/// Button adding a custom test tool.
@visibleForTesting
const debugAddCustomToolButtonKey = Key('debug_add_custom_tool_button');

/// Opens the read-only preview of the DEV search templates.
@visibleForTesting
const debugDevSearchPreviewButtonKey = Key('debug_dev_search_preview');

/// One stored custom test tool row.
@visibleForTesting
Key debugCustomToolRowKey(String id) =>
    ValueKey<String>('debug_custom_tool_row_$id');

class _DebugPageState extends State<DebugPage> {
  _DebugAction? _runningAction;

  bool get _isBusy => _runningAction != null;

  Future<void> _createOversizedConversation() async {
    await _runAction(
      action: _DebugAction.oversized,
      busyMessage: (l10n) => l10n.debugPageCreatingOversizedConversation,
      createSeed: (l10n, assistantId) =>
          DebugConversationFactory.createOversizedConversation(
            title: l10n.debugPageOversizedConversationTitle(30),
            assistantId: assistantId,
            chunkText: l10n.debugPageOversizedConversationSeedText,
          ),
    );
  }

  Future<void> _createManyMessagesConversation() async {
    await _runAction(
      action: _DebugAction.manyMessages,
      busyMessage: (l10n) => l10n.debugPageCreatingManyMessagesConversation,
      createSeed: (l10n, assistantId) =>
          DebugConversationFactory.createManyMessagesConversation(
            title: l10n.debugPageManyMessagesConversationTitle(
              DebugConversationFactory.manyMessagesCount,
            ),
            assistantId: assistantId,
            contentBuilder: (index, role) =>
                l10n.debugPageManyMessagesSeedText(role, index + 1),
          ),
    );
  }

  Future<void> _createLongReasoningConversation() async {
    await _runAction(
      action: _DebugAction.longReasoning,
      busyMessage: (l10n) => l10n.debugPageCreatingLongReasoningConversation,
      createSeed: (l10n, assistantId) =>
          DebugConversationFactory.createLongReasoningConversation(
            title: l10n.debugPageLongReasoningConversationTitle(
              DebugConversationFactory.longReasoningMessagesCount,
            ),
            assistantId: assistantId,
          ),
    );
  }

  Future<void> _createDailyMixedMarkdownConversation() async {
    await _runAction(
      action: _DebugAction.dailyMixedMarkdown,
      busyMessage: (l10n) =>
          l10n.debugPageCreatingDailyMixedMarkdownConversation,
      createSeed: (l10n, assistantId) =>
          DebugConversationFactory.createDailyMixedMarkdownConversation(
            title: l10n.debugPageDailyMixedMarkdownConversationTitle(
              DebugConversationFactory.dailyMixedMarkdownMessagesCount,
            ),
            assistantId: assistantId,
          ),
    );
  }

  Future<void> _runAction({
    required _DebugAction action,
    required String Function(AppLocalizations l10n) busyMessage,
    required DebugConversationSeed Function(
      AppLocalizations l10n,
      String? assistantId,
    )
    createSeed,
  }) async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    final assistant = context.read<AssistantProvider>().currentAssistant;
    if (assistant == null) {
      showAppSnackBar(
        context,
        message: l10n.debugPageNoCurrentAssistant,
        type: NotificationType.error,
      );
      return;
    }

    setState(() => _runningAction = action);
    showAppSnackBar(context, message: busyMessage(l10n));

    try {
      final seed = createSeed(l10n, assistant.id);
      await context.read<ChatService>().restoreConversation(
        seed.conversation,
        seed.messages,
      );
      if (!mounted) return;
      showAppSnackBar(
        context,
        message: l10n.debugPageConversationCreated(seed.messages.length),
        type: NotificationType.success,
      );
    } catch (error) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        message: l10n.debugPageCreateConversationFailed(error.toString()),
        type: NotificationType.error,
      );
    } finally {
      if (mounted) {
        setState(() => _runningAction = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: l10n.settingsPageBackButton,
          icon: Icon(Lucide.ArrowLeft, color: cs.onSurface),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(l10n.debugPageTitle),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
        children: [
          _DebugSectionCard(
            title: l10n.debugProbeTitle,
            children: const [_ProbeSettingsCard()],
          ),
          const SizedBox(height: 16),
          _DebugSectionCard(
            title: l10n.devToolsDevSearchTitle,
            children: const [_DevSearchCard()],
          ),
          const SizedBox(height: 16),
          _DebugSectionCard(
            title: l10n.devToolsCustomToolsTitle,
            children: const [_CustomTestToolsCard()],
          ),
          const SizedBox(height: 16),
          _DebugSectionCard(
            title: l10n.debugPageConversationToolsTitle,
            children: [
              IosTileButton(
                key: debugCreateOversizedConversationButtonKey,
                label: _runningAction == _DebugAction.oversized
                    ? l10n.debugPageCreatingButton
                    : l10n.debugPageCreateOversizedConversationButton,
                icon: Lucide.Database,
                backgroundColor: cs.primary,
                enabled: !_isBusy,
                onTap: _createOversizedConversation,
              ),
              const SizedBox(height: 12),
              IosTileButton(
                key: debugCreateManyMessagesConversationButtonKey,
                label: _runningAction == _DebugAction.manyMessages
                    ? l10n.debugPageCreatingButton
                    : l10n.debugPageCreateManyMessagesConversationButton,
                icon: Lucide.MessagesSquare,
                backgroundColor: cs.primary,
                enabled: !_isBusy,
                onTap: _createManyMessagesConversation,
              ),
              const SizedBox(height: 12),
              IosTileButton(
                key: debugCreateDailyMixedMarkdownConversationButtonKey,
                label: _runningAction == _DebugAction.dailyMixedMarkdown
                    ? l10n.debugPageCreatingButton
                    : l10n.debugPageCreateDailyMixedMarkdownConversationButton,
                icon: Lucide.FileText,
                backgroundColor: cs.primary,
                enabled: !_isBusy,
                onTap: _createDailyMixedMarkdownConversation,
              ),
              const SizedBox(height: 12),
              IosTileButton(
                key: debugCreateLongReasoningConversationButtonKey,
                label: _runningAction == _DebugAction.longReasoning
                    ? l10n.debugPageCreatingButton
                    : l10n.debugPageCreateLongReasoningConversationButton,
                icon: Lucide.Brain,
                backgroundColor: cs.primary,
                enabled: !_isBusy,
                onTap: _createLongReasoningConversation,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _DebugAction { oversized, manyMessages, dailyMixedMarkdown, longReasoning }

/// Probe settings card body: the switch, the two tool names, the activation
/// prompt and the packing switches. Every edit is written straight to
/// [SettingsProvider] because the request layer reads the probe config each
/// time it sends a message.
class _ProbeSettingsCard extends StatefulWidget {
  const _ProbeSettingsCard();

  @override
  State<_ProbeSettingsCard> createState() => _ProbeSettingsCardState();
}

class _ProbeSettingsCardState extends State<_ProbeSettingsCard> {
  late final TextEditingController _readToolNameController;
  late final TextEditingController _writeToolNameController;
  late final TextEditingController _activationContentController;

  @override
  void initState() {
    super.initState();
    final probe = context.read<SettingsProvider>().toolAvailabilityProbe;
    _readToolNameController = TextEditingController(text: probe.readToolName);
    _writeToolNameController = TextEditingController(text: probe.writeToolName);
    _activationContentController = TextEditingController(
      text: probe.activationContent,
    );
  }

  @override
  void dispose() {
    _readToolNameController.dispose();
    _writeToolNameController.dispose();
    _activationContentController.dispose();
    super.dispose();
  }

  /// Applies [change] to the stored probe config.
  void _update(
    ToolAvailabilityProbeConfig Function(ToolAvailabilityProbeConfig) change,
  ) {
    final settings = context.read<SettingsProvider>();
    unawaited(
      settings.setToolAvailabilityProbe(change(settings.toolAvailabilityProbe)),
    );
  }

  // An invalid name is still stored; the request layer skips the probe while
  // validate() reports a problem, so the user keeps what was typed.
  void _saveToolNames() {
    _update(
      (probe) => probe.copyWith(
        readToolName: _readToolNameController.text,
        writeToolName: _writeToolNameController.text,
      ),
    );
  }

  void _saveActivationContent() {
    _update(
      (probe) =>
          probe.copyWith(activationContent: _activationContentController.text),
    );
  }

  void _restoreDefaultActivationContent() {
    final template = ToolAvailabilityProbeConfig.defaultActivationContent;
    _activationContentController.text = template;
    _update((probe) => probe.copyWith(activationContent: template));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final probe = context.watch<SettingsProvider>().toolAvailabilityProbe;
    final errorText = _validationMessage(l10n, probe.validate());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IosSwitchRow(
          key: debugProbeSwitchKey,
          label: l10n.debugProbeEnable,
          subtitle: l10n.debugProbeRisk,
          padding: const EdgeInsets.symmetric(vertical: 10),
          value: probe.enabled,
          onChanged: (value) =>
              _update((probe) => probe.copyWith(enabled: value)),
        ),
        if (probe.enabled) ...[
          IosFormTextField(
            key: debugProbeReadToolNameFieldKey,
            label: l10n.debugProbeReadToolName,
            controller: _readToolNameController,
            outerPadding: const EdgeInsets.fromLTRB(0, 14, 0, 0),
            onChanged: (_) => _saveToolNames(),
          ),
          IosFormTextField(
            key: debugProbeWriteToolNameFieldKey,
            label: l10n.debugProbeWriteToolName,
            controller: _writeToolNameController,
            outerPadding: const EdgeInsets.fromLTRB(0, 14, 0, 0),
            onChanged: (_) => _saveToolNames(),
          ),
          if (errorText != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 10, 2, 0),
              child: Text(
                errorText,
                style: TextStyle(fontSize: 13, color: cs.error),
              ),
            ),
          IosFormTextField(
            label: l10n.debugProbeActivationContent,
            controller: _activationContentController,
            minLines: 4,
            maxLines: 10,
            inlineLabel: false,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            outerPadding: const EdgeInsets.fromLTRB(0, 20, 0, 0),
            onChanged: (_) => _saveActivationContent(),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: IosTileButton(
              icon: Lucide.RotateCcw,
              label: l10n.debugProbeRestoreDefault,
              onTap: _restoreDefaultActivationContent,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            l10n.debugProbePackFormat,
            style: TextStyle(
              fontSize: 13,
              fontWeight: AppFontWeights.semibold,
              color: cs.onSurface.withValues(alpha: 0.8),
            ),
          ),
          const SizedBox(height: 8),
          SegmentedTabs(
            key: debugProbePackFormatTabsKey,
            tabs: [
              SegmentedTab(label: l10n.debugProbePackFormatXml),
              SegmentedTab(label: l10n.debugProbePackFormatJson),
            ],
            index: probe.packFormat.index,
            onChanged: (index) => _update(
              (probe) =>
                  probe.copyWith(packFormat: ProbePackFormat.values[index]),
            ),
          ),
          const SizedBox(height: 8),
          IosSwitchRow(
            label: l10n.debugProbePackInstructionInjection,
            subtitle: l10n.debugProbePackInstructionInjectionHint,
            padding: const EdgeInsets.symmetric(vertical: 10),
            value: probe.packInstructionInjection,
            onChanged: (value) => _update(
              (probe) => probe.copyWith(packInstructionInjection: value),
            ),
          ),
          IosSwitchRow(
            label: l10n.debugProbePackSystemWorldBook,
            subtitle: l10n.debugProbePackSystemWorldBookHint,
            padding: const EdgeInsets.symmetric(vertical: 10),
            value: probe.packSystemWorldBook,
            onChanged: (value) =>
                _update((probe) => probe.copyWith(packSystemWorldBook: value)),
          ),
        ],
      ],
    );
  }
}

/// DEV search settings: one switch, the opt-in network switch, the model that
/// writes the answer, the engine tried first and the two templates.
///
/// The declaration itself is the native `search_web` tool, so its name,
/// description and arguments are not editable here.
class _DevSearchCard extends StatefulWidget {
  const _DevSearchCard();

  @override
  State<_DevSearchCard> createState() => _DevSearchCardState();
}

class _DevSearchCardState extends State<_DevSearchCard> {
  late final TextEditingController _systemTemplateController;
  late final TextEditingController _userTemplateController;

  @override
  void initState() {
    super.initState();
    final config = context.read<SettingsProvider>().devSearch;
    _systemTemplateController = TextEditingController(
      text: config.systemTemplate,
    );
    _userTemplateController = TextEditingController(text: config.userTemplate);
  }

  @override
  void dispose() {
    _systemTemplateController.dispose();
    _userTemplateController.dispose();
    super.dispose();
  }

  void _update(DevSearchConfig Function(DevSearchConfig) change) {
    final settings = context.read<SettingsProvider>();
    unawaited(settings.setDevSearch(change(settings.devSearch)));
  }

  Future<void> _pickModel() async {
    final config = context.read<SettingsProvider>().devSearch;
    final selection = await showModelSelector(
      context,
      initialProviderKey: config.modelProviderKey,
      initialModelId: config.modelId,
    );
    if (selection == null || !mounted) return;
    _update(
      (config) => config.copyWith(
        modelProviderKey: selection.providerKey,
        modelId: selection.modelId,
      ),
    );
  }

  Future<void> _pickEngine() async {
    final l10n = AppLocalizations.of(context)!;
    final settings = context.read<SettingsProvider>();
    final config = settings.devSearch;
    final selected = await showOptionSheet<String>(
      context,
      title: l10n.devToolsEngineTitle,
      selected: config.preferredEngineId,
      items: [
        OptionSheetItem<String>(value: '', label: l10n.devToolsEngineRandom),
        for (final service in settings.searchServices)
          OptionSheetItem<String>(
            value: service.id,
            label: SearchService.getService(service).name,
          ),
      ],
    );
    if (selected == null || !mounted) return;
    _update((config) => config.copyWith(preferredEngineId: selected));
  }

  void _restoreTemplates() {
    _systemTemplateController.text = DevSearchConfig.defaultSystemTemplate;
    _userTemplateController.text = DevSearchConfig.defaultUserTemplate;
    _update(
      (config) => config.copyWith(
        systemTemplate: DevSearchConfig.defaultSystemTemplate,
        userTemplate: DevSearchConfig.defaultUserTemplate,
      ),
    );
  }

  String _engineLabel(AppLocalizations l10n, SettingsProvider settings) {
    final id = settings.devSearch.preferredEngineId;
    if (id.trim().isEmpty) return l10n.devToolsEngineRandom;
    for (final service in settings.searchServices) {
      if (service.id == id) return SearchService.getService(service).name;
    }
    return l10n.devToolsEngineRandom;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final settings = context.watch<SettingsProvider>();
    final config = settings.devSearch;
    final errorCode = config.validate();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IosSwitchRow(
          key: debugDevSearchSwitchKey,
          label: l10n.devToolsDevSearchEnable,
          subtitle: l10n.devToolsDevSearchRisk,
          padding: const EdgeInsets.symmetric(vertical: 10),
          value: config.enabled,
          onChanged: (value) =>
              _update((config) => config.copyWith(enabled: value)),
        ),
        if (config.enabled) ...[
          IosNavRow(
            key: debugDevSearchModelRowKey,
            icon: Lucide.Brain,
            label: l10n.devToolsModelTitle,
            detailText: modelLabel(l10n, config.modelId),
            onTap: _pickModel,
          ),
          if (errorCode != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
              child: Text(
                customToolErrorText(l10n, errorCode),
                style: TextStyle(fontSize: 13, color: cs.error),
              ),
            ),
          // The answer format is independent of the network switch: both are
          // fixed outputs the runtime validates separately.
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 16, 2, 0),
            child: Text(
              l10n.devToolsFormatTitle,
              style: TextStyle(
                fontSize: 13,
                fontWeight: AppFontWeights.semibold,
                color: cs.onSurface.withValues(alpha: 0.8),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SegmentedTabs(
            key: debugDevSearchFormatTabsKey,
            tabs: [
              SegmentedTab(label: l10n.devToolsFormatJson),
              SegmentedTab(label: l10n.devToolsFormatText),
            ],
            index: config.format.index,
            onChanged: (index) => _update(
              (config) =>
                  config.copyWith(format: DevSearchFormat.values[index]),
            ),
          ),
          const SizedBox(height: 6),
          IosSwitchRow(
            key: debugDevSearchNetworkSwitchKey,
            label: l10n.devToolsNetworkSearch,
            subtitle: l10n.devToolsNetworkSearchHint,
            padding: const EdgeInsets.symmetric(vertical: 10),
            value: config.networkSearchEnabled,
            onChanged: (value) => _update(
              (config) => config.copyWith(networkSearchEnabled: value),
            ),
          ),
          if (config.networkSearchEnabled)
            IosNavRow(
              key: debugDevSearchEngineRowKey,
              icon: Lucide.Search,
              label: l10n.devToolsEngineTitle,
              detailText: _engineLabel(l10n, settings),
              onTap: _pickEngine,
            ),
          IosFormTextField(
            key: debugDevSearchSystemTemplateFieldKey,
            label: l10n.devToolsSystemTemplate,
            controller: _systemTemplateController,
            minLines: 4,
            maxLines: 10,
            inlineLabel: false,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            outerPadding: const EdgeInsets.fromLTRB(0, 18, 0, 0),
            onChanged: (value) =>
                _update((config) => config.copyWith(systemTemplate: value)),
          ),
          IosFormTextField(
            key: debugDevSearchUserTemplateFieldKey,
            label: l10n.devToolsUserTemplate,
            controller: _userTemplateController,
            minLines: 4,
            maxLines: 10,
            inlineLabel: false,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            outerPadding: const EdgeInsets.fromLTRB(0, 18, 0, 0),
            onChanged: (value) =>
                _update((config) => config.copyWith(userTemplate: value)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
            child: Text(
              l10n.devToolsTemplateVariablesHint,
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: cs.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                IosTileButton(
                  key: debugDevSearchPreviewButtonKey,
                  icon: Lucide.Eye,
                  label: l10n.devToolsPreview,
                  onTap: () => showDevToolPreviewDialog(
                    context,
                    title: DevSearchConfig.toolName,
                    sections: [
                      (
                        label: l10n.devToolsSystemTemplate,
                        text: config.systemTemplate,
                      ),
                      (
                        label: l10n.devToolsUserTemplate,
                        text: config.userTemplate,
                      ),
                    ],
                  ),
                ),
                IosTileButton(
                  icon: Lucide.RotateCcw,
                  label: l10n.devToolsRestoreDefaultTemplate,
                  onTap: _restoreTemplates,
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Custom test tools: the stored list with per-tool enable switches, the
/// editor entry point and the add button.
class _CustomTestToolsCard extends StatelessWidget {
  const _CustomTestToolsCard();

  /// Routed MCP function names the current assistant can call, used to warn
  /// about a custom tool that would duplicate one of them.
  Set<String> _mcpToolNames(BuildContext context) {
    try {
      final mcp = context.watch<McpProvider>();
      final assistants = context.watch<AssistantProvider>();
      return McpToolService()
          .listAvailableToolsForAssistant(mcp, assistants, null)
          .map((tool) => tool.name)
          .toSet();
    } catch (_) {
      // Without MCP wiring the warning simply does not apply.
      return const <String>{};
    }
  }

  Future<void> _openEditor(
    BuildContext context, {
    CustomTestTool? tool,
    required List<CustomTestTool> tools,
  }) async {
    final result = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(
        builder: (_) => CustomTestToolEditorPage(
          initialTool: tool ?? CustomTestToolEditorPage.blank(),
          isNew: tool == null,
          siblingTools: tools,
          searchToolName: DevSearchConfig.toolName,
        ),
      ),
    );
    if (result == null || !context.mounted) return;
    final settings = context.read<SettingsProvider>();
    if (result is CustomTestTool) {
      await settings.upsertCustomTestTool(result);
    } else if (result is CustomTestToolDeletion && tool != null) {
      await settings.deleteCustomTestTool(tool.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final settings = context.watch<SettingsProvider>();
    final tools = settings.customTestTools;
    final listError = validateCustomToolList(
      tools,
      searchToolName: DevSearchConfig.toolName,
    );
    final probe = settings.toolAvailabilityProbe;
    final conflicts = devToolNameConflicts(
      tools: tools,
      builtInNames: BuiltInToolNames.all,
      probeNames: probeToolNames(
        enabled: probe.enabled,
        readToolName: probe.readToolName,
        writeToolName: probe.writeToolName,
      ),
      mcpNames: _mcpToolNames(context),
      searchToolName: DevSearchConfig.toolName,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.devToolsCustomToolsHint,
          style: TextStyle(
            fontSize: 12,
            height: 1.35,
            color: cs.onSurface.withValues(alpha: 0.55),
          ),
        ),
        if (listError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
            child: Text(
              customToolErrorText(l10n, listError),
              style: TextStyle(fontSize: 13, color: cs.error),
            ),
          ),
        if (conflicts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
            child: Text(
              '${l10n.devToolsErrorSameName} (${conflicts.join(', ')})',
              style: TextStyle(fontSize: 13, color: cs.error),
            ),
          ),
        if (tools.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 12, 2, 0),
            child: Text(
              l10n.devToolsNoCustomTools,
              style: TextStyle(
                fontSize: 13,
                color: cs.onSurface.withValues(alpha: 0.7),
              ),
            ),
          ),
        for (final tool in tools) ...[
          IosNavRow(
            key: debugCustomToolRowKey(tool.id),
            icon: Lucide.Wrench,
            label: tool.name,
            subtitle: tool.description,
            subtitleMaxLines: 2,
            trailing: IosSwitch(
              value: tool.enabled,
              onChanged: (value) =>
                  settings.setCustomTestToolEnabled(tool.id, value),
            ),
            onTap: () => _openEditor(context, tool: tool, tools: tools),
          ),
          if (tool.validate() != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 2, 2, 0),
              child: Text(
                customToolErrorText(l10n, tool.validate()!),
                style: TextStyle(fontSize: 12, color: cs.error),
              ),
            ),
        ],
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: IosTileButton(
            key: debugAddCustomToolButtonKey,
            icon: Lucide.Plus,
            label: l10n.devToolsAddCustomTool,
            onTap: () => _openEditor(context, tools: tools),
          ),
        ),
      ],
    );
  }
}

/// Localized text of a [ToolAvailabilityProbeConfig.validate] result.
String? _validationMessage(AppLocalizations l10n, String? code) {
  return switch (code) {
    'sameName' => l10n.debugProbeErrorSameName,
    'invalidName' => l10n.debugProbeErrorInvalidName,
    'reservedName' => l10n.debugProbeErrorReservedName,
    'invalidRetries' => l10n.debugProbeErrorInvalidRetries,
    _ => null,
  };
}

class _DebugSectionCard extends StatelessWidget {
  const _DebugSectionCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          width: 0.5,
          color: isDark
              ? cs.onSurface.withValues(alpha: 0.06)
              : cs.outlineVariant.withValues(alpha: 0.12),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: AppFontWeights.emphasis,
                  color: cs.onSurface,
                ),
              ),
            ),
            ...children,
          ],
        ),
      ),
    );
  }
}
