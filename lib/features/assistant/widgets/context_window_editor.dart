import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:syncfusion_flutter_core/theme.dart';
import 'package:syncfusion_flutter_sliders/sliders.dart';

import '../../../core/models/assistant.dart';
import '../../../core/providers/assistant_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../../theme/app_font_weights.dart';
import '../../../theme/design_tokens.dart';

/// Non-linear scale stops matching the context window editor ticks.
const List<int> contextWindowScaleStops = [
  1,
  64,
  128,
  256,
  512,
  1024,
  2048,
  4096,
];

/// Maps a message count in `[1, 4096]` to a continuous slider position in
/// `[0.0, contextWindowScaleStops.length - 1]`.
double contextWindowValueToPosition(int value) {
  final clamped = value.clamp(
    Assistant.minContextMessageSize,
    Assistant.maxContextMessageSize,
  );
  for (var i = 0; i < contextWindowScaleStops.length - 1; i++) {
    final low = contextWindowScaleStops[i];
    final high = contextWindowScaleStops[i + 1];
    if (clamped <= high) {
      return i + (clamped - low) / (high - low);
    }
  }
  return (contextWindowScaleStops.length - 1).toDouble();
}

/// Maps a continuous slider position back to an integer message count in
/// `[1, 4096]`.
int contextWindowPositionToValue(double position) {
  final maxPos = (contextWindowScaleStops.length - 1).toDouble();
  final clamped = position.clamp(0.0, maxPos);
  if (clamped >= maxPos) return Assistant.maxContextMessageSize;
  final index = clamped.floor().clamp(0, contextWindowScaleStops.length - 2);
  final frac = clamped - index;
  final low = contextWindowScaleStops[index];
  final high = contextWindowScaleStops[index + 1];
  return (low + frac * (high - low)).round().clamp(
    Assistant.minContextMessageSize,
    Assistant.maxContextMessageSize,
  );
}

/// Applies a new target bound while preserving `1 <= target <= limit <= 4096`.
({int target, int limit}) clampContextWindowWithTarget(
  int rawTarget,
  int currentLimit,
) {
  final target = rawTarget
      .clamp(Assistant.minContextMessageSize, Assistant.maxContextMessageSize)
      .toInt();
  final limit = currentLimit < target
      ? target
      : currentLimit
            .clamp(
              Assistant.minContextMessageSize,
              Assistant.maxContextMessageSize,
            )
            .toInt();
  return (target: target, limit: limit);
}

/// Applies a new limit bound while preserving `1 <= target <= limit <= 4096`.
({int target, int limit}) clampContextWindowWithLimit(
  int currentTarget,
  int rawLimit,
) {
  final limit = rawLimit
      .clamp(Assistant.minContextMessageSize, Assistant.maxContextMessageSize)
      .toInt();
  final target = currentTarget > limit
      ? limit
      : currentTarget
            .clamp(
              Assistant.minContextMessageSize,
              Assistant.maxContextMessageSize,
            )
            .toInt();
  return (target: target, limit: limit);
}

/// Shared rolling-window editor used by the mobile bottom sheet and the desktop
/// assistant pane.
///
/// Both bounds are edited locally and committed together, so an old fixed count
/// is never rewritten into a wider range just because one slider moved. When
/// both bounds are equal the assistant keeps the legacy fixed message count,
/// and that value is written to `contextMessageSize` as well so the old path
/// sends exactly the shown number.
class ContextWindowEditor extends StatefulWidget {
  const ContextWindowEditor({
    super.key,
    required this.assistantId,
    this.onExactInput,
  });

  final String assistantId;

  /// Optional numeric entry, provided by the host library so the exact-value
  /// dialog stays where its private helpers live.
  final Future<int?> Function(int initial, {String? title})? onExactInput;

  @override
  State<ContextWindowEditor> createState() => _ContextWindowEditorState();
}

class _ContextWindowEditorState extends State<ContextWindowEditor> {
  static const int _min = Assistant.minContextMessageSize;
  static const int _max = Assistant.maxContextMessageSize;

  late int _target;
  late int _limit;
  bool _seeded = false;

  int _targetFrom(Assistant a) => (a.contextWindowTarget ?? a.contextMessageSize)
      .clamp(_min, _max)
      .toInt();

  int _limitFrom(Assistant a) =>
      (a.contextWindowLimit ?? _targetFrom(a)).clamp(_min, _max).toInt();

  void _seed(Assistant a) {
    _target = _targetFrom(a);
    _limit = _limitFrom(a);
    if (_limit < _target) _limit = _target;
    _seeded = true;
  }

  @override
  void didUpdateWidget(covariant ContextWindowEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assistantId != widget.assistantId) {
      _seeded = false;
    }
  }

  Future<void> _commit() async {
    final provider = context.read<AssistantProvider>();
    final a = provider.getById(widget.assistantId);
    if (a == null) return;
    final target = _target.clamp(_min, _max).toInt();
    final limit = _limit.clamp(target, _max).toInt();
    if (a.contextWindowTarget == target &&
        a.contextWindowLimit == limit &&
        (target != limit || a.contextMessageSize == target)) {
      return;
    }
    await provider.updateAssistant(
      a.copyWith(
        limitContextMessages: true,
        contextWindowTarget: target,
        contextWindowLimit: limit,
        // Equal bounds are the legacy fixed count; keep it exact.
        contextMessageSize: target == limit ? target : a.contextMessageSize,
      ),
    );
  }

  Future<void> _editBound({
    required int initial,
    required String title,
    required void Function(int value) onApply,
  }) async {
    final exact = widget.onExactInput;
    final value = exact != null
        ? await exact(initial, title: title)
        : await _showFallbackNumericDialog(
            context,
            initial: initial,
            title: title,
          );
    if (value == null || !mounted) return;
    setState(() => onApply(value));
    await _commit();
  }

  Future<int?> _showFallbackNumericDialog(
    BuildContext context, {
    required int initial,
    required String title,
  }) async {
    final controller = TextEditingController(
      text: initial.clamp(_min, _max).toString(),
    );
    try {
      return await showDialog<int>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) {
            final parsed = int.tryParse(controller.text);
            void submit() {
              if (parsed == null) return;
              Navigator.of(ctx).pop(parsed.clamp(_min, _max).toInt());
            }

            final l10n = AppLocalizations.of(context)!;
            return AlertDialog(
              title: Text(title),
              content: TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                onChanged: (_) => setLocal(() {}),
                onSubmitted: (_) => submit(),
                decoration: InputDecoration(helperText: '$_min-$_max'),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text(l10n.assistantEditEmojiDialogCancel),
                ),
                TextButton(
                  onPressed: parsed == null ? null : submit,
                  child: Text(l10n.assistantEditEmojiDialogSave),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final a = context.watch<AssistantProvider>().getById(widget.assistantId);
    if (a == null) return const SizedBox.shrink();
    if (!_seeded) _seed(a);

    Widget hint(String text) => Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          color: cs.onSurface.withValues(alpha: 0.6),
        ),
      ),
    );

    Widget boundTitle(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: AppFontWeights.medium,
          color: cs.onSurface.withValues(alpha: 0.8),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.assistantEditContextWindowRange(_target, _limit),
          style: TextStyle(
            fontSize: 12,
            color: cs.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 8),
        boundTitle(l10n.assistantEditContextWindowTargetTitle),
        _ContextWindowSliderRow(
          value: _target,
          pillKey: const ValueKey('context_window_target_pill'),
          onChanged: (v) => setState(() {
            final next = clampContextWindowWithTarget(v, _limit);
            _target = next.target;
            _limit = next.limit;
          }),
          onChangeEnd: (_) => _commit(),
          onPillTap: () => _editBound(
            initial: _target,
            title: l10n.assistantEditContextWindowTargetTitle,
            onApply: (v) {
              final next = clampContextWindowWithTarget(v, _limit);
              _target = next.target;
              _limit = next.limit;
            },
          ),
        ),
        hint(l10n.assistantEditContextWindowTargetDescription),
        const SizedBox(height: 10),
        boundTitle(l10n.assistantEditContextWindowLimitTitle),
        _ContextWindowSliderRow(
          value: _limit,
          pillKey: const ValueKey('context_window_limit_pill'),
          onChanged: (v) => setState(() {
            final next = clampContextWindowWithLimit(_target, v);
            _target = next.target;
            _limit = next.limit;
          }),
          onChangeEnd: (_) => _commit(),
          onPillTap: () => _editBound(
            initial: _limit,
            title: l10n.assistantEditContextWindowLimitTitle,
            onApply: (v) {
              final next = clampContextWindowWithLimit(_target, v);
              _target = next.target;
              _limit = next.limit;
            },
          ),
        ),
        hint(l10n.assistantEditContextWindowLimitDescription),
        const SizedBox(height: 6),
        hint(l10n.assistantEditContextWindowLegacyHint),
      ],
    );
  }
}

class _ContextWindowSliderRow extends StatelessWidget {
  const _ContextWindowSliderRow({
    required this.value,
    required this.pillKey,
    required this.onChanged,
    required this.onChangeEnd,
    required this.onPillTap,
  });

  final int value;
  final Key pillKey;
  final ValueChanged<int> onChanged;
  final ValueChanged<int> onChangeEnd;
  final VoidCallback onPillTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final active = cs.primary;
    final inactive = cs.onSurface.withValues(alpha: isDark ? 0.25 : 0.20);
    final maxPos = (contextWindowScaleStops.length - 1).toDouble();
    final position = contextWindowValueToPosition(value);

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SfSliderTheme(
                data: SfSliderThemeData(
                  activeTrackHeight: 8,
                  inactiveTrackHeight: 8,
                  overlayRadius: 14,
                  activeTrackColor: active,
                  inactiveTrackColor: inactive,
                  tooltipBackgroundColor: cs.primary,
                  tooltipTextStyle: TextStyle(
                    color: cs.onPrimary,
                    fontWeight: AppFontWeights.semibold,
                  ),
                  thumbStrokeColor: Colors.transparent,
                  thumbStrokeWidth: 0,
                  activeTickColor: cs.onSurface.withValues(
                    alpha: isDark ? 0.45 : 0.35,
                  ),
                  inactiveTickColor: cs.onSurface.withValues(
                    alpha: isDark ? 0.30 : 0.25,
                  ),
                  activeMinorTickColor: cs.onSurface.withValues(
                    alpha: isDark ? 0.34 : 0.28,
                  ),
                  inactiveMinorTickColor: cs.onSurface.withValues(
                    alpha: isDark ? 0.24 : 0.20,
                  ),
                ),
                child: SfSlider(
                  value: position,
                  min: 0.0,
                  max: maxPos,
                  enableTooltip: true,
                  shouldAlwaysShowTooltip: false,
                  showTicks: true,
                  showLabels: false,
                  interval: 1,
                  minorTicksPerInterval: 0,
                  activeColor: active,
                  inactiveColor: inactive,
                  tooltipShape: const SfPaddleTooltipShape(),
                  tooltipTextFormatterCallback: (actual, text) =>
                      contextWindowPositionToValue(
                        (actual as num).toDouble(),
                      ).toString(),
                  thumbIcon: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: cs.primary,
                      shape: BoxShape.circle,
                      boxShadow: isDark
                          ? []
                          : [
                              BoxShadow(
                                color: cs.shadow.withValues(alpha: 0.08),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                    ),
                  ),
                  onChanged: (v) => onChanged(
                    contextWindowPositionToValue((v as num).toDouble()),
                  ),
                  onChangeEnd: (v) => onChangeEnd(
                    contextWindowPositionToValue((v as num).toDouble()),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 18,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    for (var i = 0; i < contextWindowScaleStops.length; i++)
                      Align(
                        alignment: Alignment(
                          -1 + (i / (contextWindowScaleStops.length - 1)) * 2,
                          0,
                        ),
                        child: Text(
                          contextWindowScaleStops[i].toString(),
                          style: TextStyle(
                            fontSize: 11,
                            color: cs.onSurface.withValues(alpha: 0.65),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _ContextWindowValuePill(
          key: pillKey,
          text: value.toString(),
          onTap: onPillTap,
        ),
      ],
    );
  }
}

class _ContextWindowValuePill extends StatelessWidget {
  const _ContextWindowValuePill({
    super.key,
    required this.text,
    required this.onTap,
  });

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.primary.withValues(alpha: isDark ? 0.18 : 0.10),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: cs.primary.withValues(alpha: isDark ? 0.28 : 0.22),
          ),
          boxShadow: isDark ? [] : AppShadows.soft,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Text(
            text,
            style: TextStyle(
              color: cs.primary,
              fontWeight: AppFontWeights.emphasis,
              fontSize: 12,
            ),
          ),
        ),
      ),
    );
  }
}
