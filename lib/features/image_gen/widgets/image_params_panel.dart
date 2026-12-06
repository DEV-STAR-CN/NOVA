// Nova: the image parameter panel (aspect ratio, resolution, quality, ...).
//
// Opened from the chat input's image-mode pill and from Settings → Image
// services. It only edits the draft it is given and reports every change; the
// caller stores it (a chat provider's model overrides, or an image service
// model), so both entry points behave the same.
//
// Next to the model's own controls the panel keeps user-defined parameters
// (sent when enabled; never a generated field name) and resolution presets
// (offered as values, sent unchanged). The raw custom body rows stay available
// and are applied last, as before.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/models/image_param_definition.dart';
import '../../../core/services/model_catalog/openrouter_image_catalog.dart'
    show ImageParamSpec;
import '../../../core/services/model_override_payload_parser.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../theme/app_font_weights.dart';
import '../../../theme/app_semantic_colors.dart';
import '../../../utils/platform_utils.dart';
import '../../provider/widgets/provider_custom_request_editor.dart';
import '../../settings/widgets/custom_theme_widgets.dart' show showAppDialog;

/// Opens [child] as a dialog on desktop and as a bottom sheet on phones.
Future<void> showImageParamsPanel(
  BuildContext context, {
  required Widget child,
}) {
  if (PlatformUtils.isDesktop) {
    return showAppDialog<void>(
      context,
      maxWidth: 520,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: child,
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.overlaySurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: child,
          ),
        ),
      ),
    ),
  );
}

/// Short text of the picked values, e.g. "16:9 · 2K · High", or null when
/// nothing is picked. Shown on the image-mode pill.
String? imageParamsSummary(Map<String, Object> values, AppLocalizations l10n) {
  final parts = [
    for (final key in const ['aspect_ratio', 'resolution', 'quality'])
      if (values[key] case final v?) imageValueLabel(key, v, l10n),
    if (values['n'] case final n? when n != 1) '×$n',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Display name of a parameter; unknown ones show as they are sent.
String imageParamLabel(String key, AppLocalizations l10n) => switch (key) {
  'aspect_ratio' => l10n.novaImageParamAspectRatio,
  'resolution' => l10n.novaImageParamResolution,
  'quality' => l10n.novaImageParamQuality,
  'background' => l10n.novaImageParamBackground,
  'n' => l10n.novaImageParamCount,
  'output_compression' => l10n.novaImageParamCompression,
  'output_format' => l10n.novaImageParamFormat,
  _ => key,
};

/// Display text of a value; ratios, sizes and unknown words stay as they are.
String imageValueLabel(String key, Object value, AppLocalizations l10n) {
  if (value is bool) {
    return value ? l10n.novaImageValueOn : l10n.novaImageValueOff;
  }
  if (key == 'output_format') return '$value'.toUpperCase();
  return switch ('$value') {
    'auto' => l10n.novaImageValueAuto,
    'low' => l10n.novaImageValueLow,
    'medium' => l10n.novaImageValueMedium,
    'high' => l10n.novaImageValueHigh,
    'xhigh' => l10n.novaImageValueXhigh,
    'max' => l10n.novaImageValueMax,
    'transparent' => l10n.novaImageValueTransparent,
    'opaque' => l10n.novaImageValueOpaque,
    final s => s,
  };
}

class ImageParamsPanel extends StatefulWidget {
  const ImageParamsPanel({
    super.key,
    required this.modelLabel,
    required this.specs,
    required this.values,
    required this.customParams,
    required this.presets,
    required this.bodyRows,
    required this.onDraftChanged,
    required this.onBodyChanged,
    required this.reservedCustomKeys,
    this.maxReferences,
  });

  final String modelLabel;

  /// The model's own controls, without the presets (the panel adds them).
  final Map<String, ImageParamSpec> specs;
  final Map<String, Object> values;
  final List<ImageCustomParam> customParams;
  final List<String> presets;
  final List<Map<String, String>> bodyRows;
  final int? maxReferences;

  /// Field names the request builders generate themselves.
  final Set<String> reservedCustomKeys;

  final Future<void> Function(ImageParamsDraft draft) onDraftChanged;
  final Future<void> Function(List<Map<String, String>> rows) onBodyChanged;

  /// Ranges this short are shown as one chip per value, longer ones as a
  /// slider.
  static const int _maxChipRange = 12;

  @override
  State<ImageParamsPanel> createState() => _ImageParamsPanelState();
}

class _ImageParamsPanelState extends State<ImageParamsPanel> {
  late final Map<String, Object> _values = Map<String, Object>.of(
    widget.values,
  );
  late final List<_CustomParamRow> _custom = [
    for (final param in widget.customParams) _CustomParamRow.from(param),
  ];
  late final List<String> _presets = List<String>.of(widget.presets);
  late final List<Map<String, String>> _rows = [
    for (final row in widget.bodyRows) Map<String, String>.of(row),
  ];

  @override
  void dispose() {
    for (final row in _custom) {
      row.dispose();
    }
    super.dispose();
  }

  ImageParamsDraft get _draft => ImageParamsDraft(
    values: Map<String, Object>.of(_values),
    customParams: [
      for (final row in _custom)
        if (row.param case final param?) param,
    ],
    presets: List<String>.of(_presets),
  );

  Future<void> _emit() => widget.onDraftChanged(_draft);

  Future<void> _emitBody() =>
      widget.onBodyChanged([for (final row in _rows) Map.of(row)]);

  void _pick(String key, Object? value) {
    setState(() {
      if (value == null) {
        _values.remove(key);
      } else {
        _values[key] = value;
      }
    });
    unawaited(_emit());
  }

  void _addCustom() {
    setState(() => _custom.add(_CustomParamRow.empty()));
  }

  void _removeCustom(int index) {
    setState(() => _custom.removeAt(index).dispose());
    unawaited(_emit());
  }

  void _removePreset(String value) {
    setState(() {
      _presets.remove(value);
      if (_values['resolution'] == value) _values.remove('resolution');
    });
    unawaited(_emit());
  }

  Future<void> _editPreset(BuildContext context, int index) async {
    final current = _presets[index];
    final next = await _presetDialog(context, initial: current);
    if (next == null || next.trim().isEmpty || next == current) return;
    if (!mounted) return;
    setState(() {
      _presets[index] = next;
      if (_values['resolution'] == current) _values['resolution'] = next;
    });
    unawaited(_emit());
  }

  List<String> _optionsFor(String key, ImageParamSpec spec) => spec.values;

  List<ImageCustomParamIssue?> get _issues => validateImageCustomParams([
    for (final row in _custom) row.paramOrEmpty,
  ], reservedKeys: widget.reservedCustomKeys);

  String? _issueText(
    ImageCustomParamIssue? issue,
    AppLocalizations l10n,
  ) => switch (issue) {
    null => null,
    ImageCustomParamIssue.emptyKey => l10n.novaImagePanelCustomParamEmptyKey,
    ImageCustomParamIssue.duplicateKey =>
      l10n.novaImagePanelCustomParamDuplicate,
    ImageCustomParamIssue.reservedKey => l10n.novaImagePanelCustomParamReserved,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final specs = widget.specs;
    final issues = _issues;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Lucide.Brush, size: 18, color: cs.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.novaImagePanelTitle,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: AppFontWeights.semibold,
                      color: cs.onSurface,
                    ),
                  ),
                  Text(
                    widget.modelLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ],
              ),
            ),
            if (_values.isNotEmpty)
              TextButton(
                onPressed: () {
                  setState(_values.clear);
                  unawaited(_emit());
                },
                child: Text(l10n.novaImagePanelReset),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (specs.isEmpty && _presets.isEmpty)
          _Hint(text: l10n.novaImagePanelNoParams)
        else
          for (final e in specs.entries) ...[
            _Label(text: imageParamLabel(e.key, l10n)),
            _control(context, e.key, e.value, _values[e.key]),
          ],
        if (widget.maxReferences != null) ...[
          const SizedBox(height: 12),
          Text(
            '${l10n.novaImagePanelRefsLimit} ${widget.maxReferences}',
            style: TextStyle(
              fontSize: 12,
              color: cs.onSurface.withValues(alpha: 0.55),
            ),
          ),
        ],
        const SizedBox(height: 4),
        _Label(text: l10n.novaImagePanelPresetsTitle),
        _Hint(text: l10n.novaImagePanelPresetsHint),
        if (_presets.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 2),
            child: Text(
              l10n.novaImagePanelPresetsEmpty,
              style: TextStyle(
                fontSize: 12,
                color: cs.onSurface.withValues(alpha: 0.55),
              ),
            ),
          )
        else
          for (var i = 0; i < _presets.length; i++)
            _PresetRow(
              key: ValueKey('image-preset-${_presets[i]}'),
              label: _presets[i],
              selected: _values['resolution'] == _presets[i],
              onSelect: () => _pick(
                'resolution',
                _values['resolution'] == _presets[i] ? null : _presets[i],
              ),
              onEdit: () => _editPreset(context, i),
              onDelete: () => _removePreset(_presets[i]),
            ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => _addPresetFromInput(context),
            icon: const Icon(Lucide.Plus, size: 16),
            label: Text(l10n.novaImagePanelPresetsAdd),
          ),
        ),
        const SizedBox(height: 8),
        _Label(text: l10n.novaImagePanelCustomParamsTitle),
        _Hint(text: l10n.novaImagePanelCustomParamsHint),
        for (var i = 0; i < _custom.length; i++)
          _CustomParamRowView(
            key: ValueKey(_custom[i].id),
            row: _custom[i],
            issueText: _issueText(issues[i], l10n),
            onChanged: () {
              setState(() {});
              unawaited(_emit());
            },
            onRemove: () => _removeCustom(i),
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: _addCustom,
            icon: const Icon(Lucide.Plus, size: 16),
            label: Text(l10n.novaImagePanelCustomParamsAdd),
          ),
        ),
        const SizedBox(height: 4),
        _Label(text: l10n.novaImagePanelCustomFields),
        _Hint(text: l10n.novaImagePanelCustomFieldsHint),
        ProviderCustomRequestEditor(
          headers: const <Map<String, String>>[],
          body: _rows,
          showHeader: false,
          showSectionTitles: false,
          showHeadersSection: false,
          onHeadersChanged: (_) async {},
          onBodyChanged: (rows) async {
            setState(() {
              _rows
                ..clear()
                ..addAll(rows);
            });
            await _emitBody();
          },
        ),
      ],
    );
  }

  Future<String?> _presetDialog(BuildContext context, {String initial = ''}) =>
      showDialog<String>(
        context: context,
        builder: (_) => _PresetDialog(initial: initial),
      );

  Future<void> _addPresetFromInput(BuildContext context) async {
    final value = await _presetDialog(context);
    if (value == null || value.trim().isEmpty) return;
    if (_presets.contains(value)) return;
    if (!mounted) return;
    setState(() => _presets.add(value));
    unawaited(_emit());
  }

  Widget _control(
    BuildContext context,
    String key,
    ImageParamSpec spec,
    Object? value,
  ) {
    final l10n = AppLocalizations.of(context)!;
    _Chip defaultChip() => _Chip(
      label: l10n.novaImagePanelDefault,
      selected: value == null,
      onTap: () => _pick(key, null),
    );
    switch (spec.type) {
      case 'enum':
        return _Chips([
          defaultChip(),
          for (final v in _optionsFor(key, spec))
            _Chip(
              label: imageValueLabel(key, v, l10n),
              selected: value == v,
              onTap: () => _pick(key, v),
            ),
        ]);
      case 'boolean':
        return _Chips([
          defaultChip(),
          for (final v in const [true, false])
            _Chip(
              label: imageValueLabel(key, v, l10n),
              selected: value == v,
              onTap: () => _pick(key, v),
            ),
        ]);
      case 'range':
        final min = (spec.min ?? 0).toInt();
        final max = (spec.max ?? 100).toInt();
        if (max - min <= ImageParamsPanel._maxChipRange) {
          return _Chips([
            defaultChip(),
            for (var v = min; v <= max; v++)
              _Chip(
                label: '$v',
                selected: value == v,
                onTap: () => _pick(key, v),
              ),
          ]);
        }
        return _RangeSlider(
          min: min,
          max: max,
          value: value is num ? value.toInt() : null,
          defaultChip: defaultChip(),
          onChanged: (v) => _pick(key, v),
        );
    }
    return const SizedBox.shrink();
  }
}

/// One editable custom parameter row and its controllers.
class _CustomParamRow {
  _CustomParamRow({
    required this.keyController,
    required this.valueController,
    required this.enabled,
  }) : id = UniqueKey();

  factory _CustomParamRow.from(ImageCustomParam param) => _CustomParamRow(
    keyController: TextEditingController(text: param.key),
    valueController: TextEditingController(
      text: param.value == null ? '' : '${param.value}',
    ),
    enabled: param.enabled,
  );

  factory _CustomParamRow.empty() => _CustomParamRow(
    keyController: TextEditingController(),
    valueController: TextEditingController(),
    enabled: true,
  );

  final Key id;
  final TextEditingController keyController;
  final TextEditingController valueController;
  bool enabled;

  ImageCustomParam get paramOrEmpty => ImageCustomParam(
    key: keyController.text,
    value: valueController.text.trim().isEmpty
        ? null
        : ModelOverridePayloadParser.parseOverrideValue(valueController.text),
    enabled: enabled,
  );

  ImageCustomParam? get param {
    final value = paramOrEmpty;
    return value.key.trim().isEmpty ? null : value;
  }

  void dispose() {
    keyController.dispose();
    valueController.dispose();
  }
}

class _CustomParamRowView extends StatelessWidget {
  const _CustomParamRowView({
    super.key,
    required this.row,
    required this.issueText,
    required this.onChanged,
    required this.onRemove,
  });

  final _CustomParamRow row;
  final String? issueText;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 4,
                child: TextField(
                  controller: row.keyController,
                  onChanged: (_) => onChanged(),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: l10n.novaImagePanelCustomParamKeyHint,
                    errorText: issueText,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 5,
                child: TextField(
                  controller: row.valueController,
                  onChanged: (_) => onChanged(),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: l10n.novaImagePanelCustomParamValueHint,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Tooltip(
                message: l10n.novaImagePanelCustomParamEnabled,
                child: Switch(
                  value: row.enabled,
                  onChanged: (value) {
                    row.enabled = value;
                    onChanged();
                  },
                ),
              ),
              IconButton(
                tooltip: l10n.novaImageServicesDeleteTooltip,
                onPressed: onRemove,
                icon: Icon(Lucide.X, size: 16, color: cs.onSurface),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 6, left: 2),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: AppFontWeights.medium,
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.8),
      ),
    ),
  );
}

class _Hint extends StatelessWidget {
  const _Hint({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 2, bottom: 6),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.55),
      ),
    ),
  );
}

class _Chips extends StatelessWidget {
  const _Chips(this.chips);

  final List<Widget> chips;

  @override
  Widget build(BuildContext context) =>
      Wrap(spacing: 6, runSpacing: 6, children: chips);
}

/// Asks for one resolution preset value, prefilled when editing.
class _PresetDialog extends StatefulWidget {
  const _PresetDialog({required this.initial});

  final String initial;

  @override
  State<_PresetDialog> createState() => _PresetDialogState();
}

class _PresetDialogState extends State<_PresetDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(
        widget.initial.isEmpty
            ? l10n.novaImagePanelPresetsAdd
            : l10n.novaImagePanelPresetsTitle,
      ),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(hintText: l10n.novaImageParamResolution),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(MaterialLocalizations.of(context).okButtonLabel),
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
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
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? cs.primary.withValues(alpha: 0.14)
                : cs.onSurface.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? cs.primary.withValues(alpha: 0.5)
                  : Colors.transparent,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected
                  ? AppFontWeights.semibold
                  : AppFontWeights.regular,
              color: selected ? cs.primary : cs.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

/// One saved resolution preset: tap to pick it, edit or remove it here.
class _PresetRow extends StatelessWidget {
  const _PresetRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelect,
    required this.onEdit,
    required this.onDelete,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: _Chip(label: label, selected: selected, onTap: onSelect),
            ),
          ),
          IconButton(
            tooltip: l10n.novaImageServicesEditTooltip,
            onPressed: onEdit,
            icon: Icon(Lucide.SquarePen, size: 16, color: cs.onSurface),
          ),
          IconButton(
            tooltip: l10n.novaImageServicesDeleteTooltip,
            onPressed: onDelete,
            icon: Icon(Lucide.X, size: 16, color: cs.onSurface),
          ),
        ],
      ),
    );
  }
}

/// A slider for long ranges. Unset ("default") shows the slider dimmed at
/// its maximum until the user drags it.
class _RangeSlider extends StatelessWidget {
  const _RangeSlider({
    required this.min,
    required this.max,
    required this.value,
    required this.defaultChip,
    required this.onChanged,
  });

  final int min;
  final int max;
  final int? value;
  final Widget defaultChip;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final shown = (value ?? max).clamp(min, max);
    return Row(
      children: [
        defaultChip,
        Expanded(
          child: Opacity(
            opacity: value == null ? 0.45 : 1,
            child: Slider(
              min: min.toDouble(),
              max: max.toDouble(),
              divisions: max - min,
              value: shown.toDouble(),
              onChanged: (v) => onChanged(v.round()),
            ),
          ),
        ),
        SizedBox(
          width: 36,
          child: Text(
            value == null ? '' : '$shown',
            textAlign: TextAlign.end,
            style: TextStyle(
              fontSize: 13,
              color: cs.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
