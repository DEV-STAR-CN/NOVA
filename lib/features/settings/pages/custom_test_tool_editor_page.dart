import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../../core/services/tools/virtual_tools/custom_test_tool.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_form_text_field.dart';
import '../../../shared/widgets/ios_settings_rows.dart';
import '../../../shared/widgets/ios_tactile.dart';
import '../../../shared/widgets/ios_tile_button.dart';
import '../../../shared/widgets/section_card.dart';
import '../../../shared/widgets/segmented_tabs.dart';
import '../../../theme/app_font_weights.dart';
import '../../model/widgets/model_select_sheet.dart';
import '../widgets/dev_tool_preview_dialog.dart';

/// Result modes in the order the segmented control shows them.
const List<CustomTestToolResultMode> customToolResultModes =
    CustomTestToolResultMode.values;

/// Keys the page tests drive: one form, one save, one delete.
@visibleForTesting
const customToolEditorNameFieldKey = Key('dev_tool_editor_name');

@visibleForTesting
const customToolEditorSaveButtonKey = Key('dev_tool_editor_save');

@visibleForTesting
const customToolEditorDeleteButtonKey = Key('dev_tool_editor_delete');

@visibleForTesting
const customToolEditorAddParamButtonKey = Key('dev_tool_editor_add_param');

/// Opens the read-only preview of the prepared result.
@visibleForTesting
const customToolEditorPreviewButtonKey = Key('dev_tool_editor_preview');

@visibleForTesting
Key customToolEditorParamNameKey(int index) =>
    ValueKey<String>('dev_tool_editor_param_name_$index');

@visibleForTesting
Key customToolEditorParamTypeKey(int index, CustomTestToolParamType type) =>
    ValueKey<String>('dev_tool_editor_param_type_${index}_${type.name}');

@visibleForTesting
Key customToolEditorRemoveParamKey(int index) =>
    ValueKey<String>('dev_tool_editor_remove_param_$index');

/// Editor of one custom test tool: the declaration the model calls plus the
/// result it receives.
///
/// A new tool gets a generated stable id; editing keeps the stored id, so a
/// selection taken before the edit still names the same tool. The page returns
/// the edited tool, [CustomTestToolDeletion], or null when dismissed.
class CustomTestToolEditorPage extends StatefulWidget {
  const CustomTestToolEditorPage({
    super.key,
    required this.initialTool,
    this.isNew = false,
    this.siblingTools = const <CustomTestTool>[],
    this.searchToolName = 'search_web',
  });

  final CustomTestTool initialTool;
  final bool isNew;

  /// Other stored tools, used to reject a duplicate name before saving.
  final List<CustomTestTool> siblingTools;

  /// Function name of the DEV search tool, which a custom tool cannot take.
  final String searchToolName;

  /// The tool a brand-new entry starts from.
  static CustomTestTool blank() => const CustomTestTool(
    id: '',
    name: 'custom_tool',
    description: '',
    params: <CustomTestToolParam>[
      CustomTestToolParam(name: 'query', required: true),
    ],
    resultMode: CustomTestToolResultMode.fixedText,
    fixedPayload: 'Prepared result.',
  );

  @override
  State<CustomTestToolEditorPage> createState() =>
      _CustomTestToolEditorPageState();
}

class _CustomTestToolEditorPageState extends State<CustomTestToolEditorPage> {
  late final TextEditingController _nameController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _payloadController;
  late final TextEditingController _systemTemplateController;
  late final TextEditingController _userTemplateController;

  late List<CustomTestToolParam> _params;
  final List<TextEditingController> _paramNameControllers = [];
  final List<TextEditingController> _paramDescriptionControllers = [];

  late CustomTestToolResultMode _resultMode;
  late bool _enabled;
  String? _modelProviderKey;
  String? _modelId;
  String? _errorCode;

  @override
  void initState() {
    super.initState();
    final tool = widget.initialTool;
    _nameController = TextEditingController(text: tool.name);
    _descriptionController = TextEditingController(text: tool.description);
    _payloadController = TextEditingController(text: tool.fixedPayload);
    _systemTemplateController = TextEditingController(
      text: tool.systemTemplate,
    );
    _userTemplateController = TextEditingController(text: tool.userTemplate);
    _params = List<CustomTestToolParam>.of(tool.params);
    for (final param in _params) {
      _paramNameControllers.add(TextEditingController(text: param.name));
      _paramDescriptionControllers.add(
        TextEditingController(text: param.description),
      );
    }
    _resultMode = tool.resultMode;
    _enabled = tool.enabled;
    _modelProviderKey = tool.modelProviderKey;
    _modelId = tool.modelId;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _payloadController.dispose();
    _systemTemplateController.dispose();
    _userTemplateController.dispose();
    for (final controller in _paramNameControllers) {
      controller.dispose();
    }
    for (final controller in _paramDescriptionControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  /// Builds the tool from the form, before validation.
  CustomTestTool _compose() {
    final base = widget.initialTool;
    return base.copyWith(
      id: base.id.isEmpty ? const Uuid().v4() : base.id,
      name: _nameController.text.trim(),
      description: _descriptionController.text.trim(),
      enabled: _enabled,
      params: [
        for (var index = 0; index < _params.length; index++)
          _params[index].copyWith(
            name: _paramNameControllers[index].text.trim(),
            description: _paramDescriptionControllers[index].text.trim(),
          ),
      ],
      resultMode: _resultMode,
      fixedPayload: _payloadController.text,
      modelProviderKey: _modelProviderKey,
      modelId: _modelId,
      clearModel: _modelProviderKey == null || _modelId == null,
      systemTemplate: _systemTemplateController.text,
      userTemplate: _userTemplateController.text,
    );
  }

  /// Null when the form can be saved, otherwise the code to localize.
  String? _validate(CustomTestTool tool) {
    final own = tool.validate();
    if (own != null) return own;
    final siblings = [
      for (final sibling in widget.siblingTools)
        if (sibling.id != widget.initialTool.id) sibling,
    ];
    return validateCustomToolList([
      ...siblings,
      tool,
    ], searchToolName: widget.searchToolName);
  }

  void _save() {
    final tool = _compose();
    final error = _validate(tool);
    if (error != null) {
      setState(() => _errorCode = error);
      return;
    }
    Navigator.of(context).pop(tool);
  }

  Future<void> _pickModel() async {
    final selection = await showModelSelector(
      context,
      initialProviderKey: _modelProviderKey,
      initialModelId: _modelId,
    );
    if (selection == null || !mounted) return;
    setState(() {
      _modelProviderKey = selection.providerKey;
      _modelId = selection.modelId;
      _errorCode = null;
    });
  }

  void _addParam() {
    setState(() {
      final param = CustomTestToolParam(name: 'param${_params.length + 1}');
      _params = [..._params, param];
      _paramNameControllers.add(TextEditingController(text: param.name));
      _paramDescriptionControllers.add(TextEditingController());
    });
  }

  void _removeParam(int index) {
    setState(() {
      _params = [..._params]..removeAt(index);
      _paramNameControllers.removeAt(index).dispose();
      _paramDescriptionControllers.removeAt(index).dispose();
    });
  }

  void _updateParam(int index, CustomTestToolParam param) {
    setState(() {
      _params = [..._params];
      _params[index] = param;
      _errorCode = null;
    });
  }

  void _restoreTemplates() {
    setState(() {
      _systemTemplateController.text = CustomTestTool.defaultSystemTemplate;
      _userTemplateController.text = CustomTestTool.defaultUserTemplate;
    });
  }

  /// Shows the prepared result as plain text, so a simulated answer can be
  /// inspected without any clickable fictional source.
  Future<void> _preview() async {
    final l10n = AppLocalizations.of(context)!;
    final tool = _compose();
    final sections = <({String label, String text})>[
      if (!tool.usesModel)
        (
          label: tool.wantsJson
              ? l10n.devToolsCustomToolFixedJson
              : l10n.devToolsCustomToolFixedText,
          text: tool.fixedPayload,
        )
      else ...[
        (label: l10n.devToolsSystemTemplate, text: tool.systemTemplate),
        (label: l10n.devToolsUserTemplate, text: tool.userTemplate),
      ],
    ];
    await showDevToolPreviewDialog(
      context,
      title: tool.name,
      sections: sections,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final usesModel =
        _resultMode == CustomTestToolResultMode.modelText ||
        _resultMode == CustomTestToolResultMode.modelJson;
    final fixedJson = _resultMode == CustomTestToolResultMode.fixedJson;

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        leading: Tooltip(
          message: l10n.settingsPageBackButton,
          child: IosIconButton(
            icon: Lucide.ArrowLeft,
            color: cs.onSurface,
            size: 22,
            minSize: 44,
            semanticLabel: l10n.settingsPageBackButton,
            onTap: () => Navigator.of(context).maybePop(),
          ),
        ),
        title: Text(
          widget.isNew
              ? l10n.devToolsCustomToolNewTitle
              : l10n.devToolsCustomToolEditTitle,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          SectionCard(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            children: [
              IosFormTextField(
                key: customToolEditorNameFieldKey,
                label: l10n.devToolsCustomToolName,
                hintText: l10n.devToolsCustomToolNameHint,
                controller: _nameController,
                onChanged: (_) => setState(() => _errorCode = null),
              ),
              IosFormTextField(
                label: l10n.devToolsCustomToolDescription,
                controller: _descriptionController,
                minLines: 2,
                maxLines: 4,
                inlineLabel: false,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                outerPadding: const EdgeInsets.only(top: 14),
              ),
              IosSwitchRow(
                label: l10n.devToolsCustomToolEnabled,
                subtitle: l10n.devToolsCustomToolEnabledHint,
                padding: const EdgeInsets.only(top: 10),
                value: _enabled,
                onChanged: (value) => setState(() => _enabled = value),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _SectionTitle(text: l10n.devToolsCustomToolParamsTitle),
          SectionCard(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
            children: [
              if (_params.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    l10n.devToolsCustomToolParamsEmpty,
                    style: TextStyle(
                      fontSize: 13,
                      color: cs.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              for (var index = 0; index < _params.length; index++)
                _ParamEditor(
                  index: index,
                  param: _params[index],
                  nameController: _paramNameControllers[index],
                  descriptionController: _paramDescriptionControllers[index],
                  onChanged: (param) => _updateParam(index, param),
                  onRemove: () => _removeParam(index),
                ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: IosTileButton(
                  key: customToolEditorAddParamButtonKey,
                  icon: Lucide.Plus,
                  label: l10n.devToolsCustomToolAddParam,
                  onTap: _addParam,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _SectionTitle(text: l10n.devToolsCustomToolResultTitle),
          SectionCard(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            children: [
              SegmentedTabs(
                tabs: [
                  for (final mode in customToolResultModes)
                    SegmentedTab(label: _resultModeLabel(l10n, mode)),
                ],
                index: customToolResultModes.indexOf(_resultMode),
                onChanged: (index) => setState(() {
                  _resultMode = customToolResultModes[index];
                  _errorCode = null;
                }),
              ),
              if (!usesModel)
                IosFormTextField(
                  label: fixedJson
                      ? l10n.devToolsCustomToolFixedJson
                      : l10n.devToolsCustomToolFixedText,
                  controller: _payloadController,
                  minLines: 4,
                  maxLines: 12,
                  inlineLabel: false,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  outerPadding: const EdgeInsets.only(top: 14),
                  onChanged: (_) => setState(() => _errorCode = null),
                ),
              if (usesModel) ...[
                IosNavRow(
                  icon: Lucide.Brain,
                  label: l10n.devToolsModelTitle,
                  detailText: modelLabel(l10n, _modelId),
                  onTap: _pickModel,
                ),
                IosFormTextField(
                  label: l10n.devToolsSystemTemplate,
                  controller: _systemTemplateController,
                  minLines: 4,
                  maxLines: 10,
                  inlineLabel: false,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  outerPadding: const EdgeInsets.only(top: 14),
                ),
                IosFormTextField(
                  label: l10n.devToolsUserTemplate,
                  controller: _userTemplateController,
                  minLines: 4,
                  maxLines: 10,
                  inlineLabel: false,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  outerPadding: const EdgeInsets.only(top: 14),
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
                  child: IosTileButton(
                    icon: Lucide.RotateCcw,
                    label: l10n.devToolsRestoreDefaultTemplate,
                    onTap: _restoreTemplates,
                  ),
                ),
              ],
            ],
          ),
          if (_errorCode != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
              child: Text(
                customToolErrorText(l10n, _errorCode!),
                style: TextStyle(fontSize: 13, color: cs.error),
              ),
            ),
          const SizedBox(height: 16),
          IosTileButton(
            key: customToolEditorPreviewButtonKey,
            icon: Lucide.Eye,
            label: l10n.devToolsPreview,
            onTap: _preview,
          ),
          const SizedBox(height: 12),
          IosTileButton(
            key: customToolEditorSaveButtonKey,
            icon: Lucide.Check,
            label: l10n.devToolsCustomToolSave,
            backgroundColor: cs.primary,
            onTap: _save,
          ),
          if (!widget.isNew) ...[
            const SizedBox(height: 12),
            IosTileButton(
              key: customToolEditorDeleteButtonKey,
              icon: Lucide.Trash2,
              label: l10n.devToolsCustomToolDelete,
              backgroundColor: cs.error,
              onTap: () =>
                  Navigator.of(context).pop(const CustomTestToolDeletion()),
            ),
          ],
        ],
      ),
    );
  }

  String _resultModeLabel(
    AppLocalizations l10n,
    CustomTestToolResultMode mode,
  ) {
    return switch (mode) {
      CustomTestToolResultMode.fixedText => l10n.devToolsResultFixedText,
      CustomTestToolResultMode.fixedJson => l10n.devToolsResultFixedJson,
      CustomTestToolResultMode.modelText => l10n.devToolsResultModelText,
      CustomTestToolResultMode.modelJson => l10n.devToolsResultModelJson,
    };
  }
}

/// Marker the editor returns when the user deleted the tool.
class CustomTestToolDeletion {
  const CustomTestToolDeletion();
}

/// Model id for the row, or the "not selected" label.
String modelLabel(AppLocalizations l10n, String? modelId) {
  final id = (modelId ?? '').trim();
  return id.isEmpty ? l10n.devToolsModelUnselected : id;
}

/// Localized text of a [CustomTestTool.validate] or list-validation code.
String customToolErrorText(AppLocalizations l10n, String code) {
  return switch (code) {
    'invalidName' => l10n.devToolsErrorInvalidName,
    'reservedName' => l10n.devToolsErrorReservedName,
    'invalidParam' => l10n.devToolsErrorInvalidParam,
    'duplicateParam' => l10n.devToolsErrorDuplicateParam,
    'invalidJson' => l10n.devToolsErrorInvalidJson,
    'missingModel' => l10n.devToolsErrorMissingModel,
    'sameName' => l10n.devToolsErrorSameName,
    'sameId' => l10n.devToolsErrorSameId,
    _ => l10n.devToolsErrorInvalidName,
  };
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: AppFontWeights.semibold,
          color: cs.onSurface.withValues(alpha: 0.8),
        ),
      ),
    );
  }
}

/// One argument row: name, JSON type, description and required flag.
class _ParamEditor extends StatelessWidget {
  const _ParamEditor({
    required this.index,
    required this.param,
    required this.nameController,
    required this.descriptionController,
    required this.onChanged,
    required this.onRemove,
  });

  final int index;
  final CustomTestToolParam param;
  final TextEditingController nameController;
  final TextEditingController descriptionController;
  final ValueChanged<CustomTestToolParam> onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: IosFormTextField(
                  key: customToolEditorParamNameKey(index),
                  label: l10n.devToolsParamName,
                  controller: nameController,
                  onChanged: (value) =>
                      onChanged(param.copyWith(name: value.trim())),
                ),
              ),
              const SizedBox(width: 8),
              IosIconButton(
                key: customToolEditorRemoveParamKey(index),
                icon: Lucide.Trash2,
                color: cs.error,
                size: 18,
                minSize: 40,
                semanticLabel: l10n.devToolsParamRemove,
                onTap: onRemove,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final type in CustomTestToolParamType.values)
                  _TypeChip(
                    key: customToolEditorParamTypeKey(index, type),
                    label: type.name,
                    selected: param.type == type,
                    onTap: () => onChanged(param.copyWith(type: type)),
                  ),
              ],
            ),
          ),
          IosFormTextField(
            label: l10n.devToolsParamDescription,
            controller: descriptionController,
            outerPadding: const EdgeInsets.only(top: 10),
            onChanged: (value) =>
                onChanged(param.copyWith(description: value.trim())),
          ),
          IosSwitchRow(
            label: l10n.devToolsParamRequired,
            padding: const EdgeInsets.only(top: 4),
            value: param.required,
            onChanged: (value) => onChanged(param.copyWith(required: value)),
          ),
        ],
      ),
    );
  }
}

class _TypeChip extends StatelessWidget {
  const _TypeChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IosCardPress(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      baseColor: selected
          ? cs.primary.withValues(alpha: 0.16)
          : cs.surfaceContainerHigh,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: AppFontWeights.medium,
          color: selected ? cs.primary : cs.onSurface,
        ),
      ),
    );
  }
}
