// Nova: the image parameter panel (aspect ratio, resolution, quality, ...).
//
// Opened from the chat input's image-mode pill now, and part of the image
// studio later. It edits ProviderConfig.modelOverrides[modelId] directly, so
// every change is saved at once and applies to the next request; see
// image_gen_params.dart for what the values mean and how they are sent.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/providers/settings_provider.dart';
import '../../../core/services/image_gen/image_gen_params.dart';
import '../../../core/services/model_catalog/openrouter_image_catalog.dart'
    show ImageParamSpec;
import '../../../core/services/model_override_payload_parser.dart';
import '../../../core/services/model_spec/model_spec_resolver.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../theme/app_font_weights.dart';
import '../../../theme/app_semantic_colors.dart';
import '../../../utils/platform_utils.dart';
import '../../provider/widgets/provider_custom_request_editor.dart';
import '../../settings/widgets/custom_theme_widgets.dart' show showAppDialog;

/// Opens the panel for [modelId] of [providerKey]: a bottom sheet on phones,
/// a dialog on desktop.
Future<void> showImageParamsPanel(
  BuildContext context, {
  required String providerKey,
  required String modelId,
}) {
  final panel = ImageParamsPanel(providerKey: providerKey, modelId: modelId);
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
          child: panel,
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
            child: panel,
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

class ImageParamsPanel extends StatelessWidget {
  const ImageParamsPanel({
    super.key,
    required this.providerKey,
    required this.modelId,
  });

  final String providerKey;
  final String modelId;

  /// Ranges this short are shown as one chip per value, longer ones as a
  /// slider.
  static const int _maxChipRange = 12;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final settings = context.watch<SettingsProvider>();
    final cfg = settings.getProviderConfig(providerKey);
    final specs = ImageGenParams.specsFor(cfg, modelId);
    final values = ImageGenParams.valuesFor(cfg, modelId);
    final maxRefs = ImageGenParams.maxReferences(cfg, modelId);
    final bodyRows = _bodyRows(cfg);

    Future<void> save(Map<String, Object> next) => settings.setProviderConfig(
      providerKey,
      ImageGenParams.withValues(
        settings.getProviderConfig(providerKey),
        modelId,
        next,
      ),
    );

    void pick(String key, Object? value) {
      final next = Map<String, Object>.of(values);
      if (value == null) {
        next.remove(key);
      } else {
        next[key] = value;
      }
      save(next);
    }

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
                    ModelSpecResolver.instance.spec(cfg, modelId).displayName,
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
            if (values.isNotEmpty)
              TextButton(
                onPressed: () => save(const {}),
                child: Text(l10n.novaImagePanelReset),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (specs.isEmpty)
          _Hint(text: l10n.novaImagePanelNoParams)
        else
          for (final e in specs.entries) ...[
            _Label(text: imageParamLabel(e.key, l10n)),
            _control(context, e.key, e.value, values[e.key], pick),
          ],
        if (maxRefs != null) ...[
          const SizedBox(height: 12),
          Text(
            '${l10n.novaImagePanelRefsLimit} $maxRefs',
            style: TextStyle(
              fontSize: 12,
              color: cs.onSurface.withValues(alpha: 0.55),
            ),
          ),
        ],
        const SizedBox(height: 8),
        _Label(text: l10n.novaImagePanelCustomFields),
        _Hint(text: l10n.novaImagePanelCustomFieldsHint),
        ProviderCustomRequestEditor(
          headers: const <Map<String, String>>[],
          body: bodyRows,
          showHeader: false,
          showSectionTitles: false,
          showHeadersSection: false,
          onHeadersChanged: (_) async {},
          onBodyChanged: (rows) => settings.setProviderConfig(
            providerKey,
            _withBodyRows(settings.getProviderConfig(providerKey), rows),
          ),
        ),
      ],
    );
  }

  Widget _control(
    BuildContext context,
    String key,
    ImageParamSpec spec,
    Object? value,
    void Function(String key, Object? value) pick,
  ) {
    final l10n = AppLocalizations.of(context)!;
    _Chip defaultChip() => _Chip(
      label: l10n.novaImagePanelDefault,
      selected: value == null,
      onTap: () => pick(key, null),
    );
    switch (spec.type) {
      case 'enum':
        return _Chips([
          defaultChip(),
          for (final v in spec.values)
            _Chip(
              label: imageValueLabel(key, v, l10n),
              selected: value == v,
              onTap: () => pick(key, v),
            ),
        ]);
      case 'boolean':
        return _Chips([
          defaultChip(),
          for (final v in const [true, false])
            _Chip(
              label: imageValueLabel(key, v, l10n),
              selected: value == v,
              onTap: () => pick(key, v),
            ),
        ]);
      case 'range':
        final min = (spec.min ?? 0).toInt();
        final max = (spec.max ?? 100).toInt();
        if (max - min <= _maxChipRange) {
          return _Chips([
            defaultChip(),
            for (var v = min; v <= max; v++)
              _Chip(
                label: '$v',
                selected: value == v,
                onTap: () => pick(key, v),
              ),
          ]);
        }
        return _RangeSlider(
          min: min,
          max: max,
          value: value is num ? value.toInt() : null,
          defaultChip: defaultChip(),
          onChanged: (v) => pick(key, v),
        );
    }
    return const SizedBox.shrink();
  }

  List<Map<String, String>> _bodyRows(ProviderConfig cfg) {
    final rows = ModelOverridePayloadParser.modelOverride(
      cfg.modelOverrides,
      modelId,
    )['body'];
    if (rows is! List) return const [];
    return [
      for (final r in rows)
        if (r is Map)
          {
            'key': '${r['key'] ?? r['name'] ?? ''}',
            'value': '${r['value'] ?? ''}',
          },
    ];
  }

  ProviderConfig _withBodyRows(
    ProviderConfig cfg,
    List<Map<String, String>> rows,
  ) {
    final overrides = Map<String, dynamic>.from(cfg.modelOverrides);
    final ov = Map<String, dynamic>.from(
      ModelOverridePayloadParser.modelOverride(overrides, modelId),
    );
    if (rows.isEmpty) {
      ov.remove('body');
    } else {
      ov['body'] = rows;
    }
    if (ov.isEmpty) {
      overrides.remove(modelId);
    } else {
      overrides[modelId] = ov;
    }
    return cfg.copyWith(modelOverrides: overrides);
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
