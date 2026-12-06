import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/models/assistant.dart';
import '../../../core/providers/assistant_provider.dart';
import '../../../l10n/app_localizations.dart';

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
  final Future<int?> Function(int initial)? onExactInput;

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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final a = context.watch<AssistantProvider>().getById(widget.assistantId);
    if (a == null) return const SizedBox.shrink();
    if (!_seeded) _seed(a);
    final rolling = _target < _limit;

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
        if (widget.onExactInput case final exact?)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () async {
                final value = await exact(_target);
                if (value == null) return;
                setState(() {
                  _target = value.clamp(_min, _max).toInt();
                  if (_limit < _target) _limit = _target;
                });
                await _commit();
              },
              child: Text(
                l10n.assistantEditContextMessagesTitle,
                style: const TextStyle(fontSize: 11),
              ),
            ),
          ),
        const SizedBox(height: 4),
        Slider(
          value: _target.toDouble(),
          min: _min.toDouble(),
          max: _max.toDouble(),
          divisions: _max - _min,
          label: _target.toString(),
          onChanged: (v) => setState(() {
            _target = v.round();
            if (_limit < _target) _limit = _target;
          }),
          onChangeEnd: (_) => _commit(),
        ),
        hint(l10n.assistantEditContextWindowTargetDescription),
        const SizedBox(height: 8),
        Slider(
          value: _limit.toDouble(),
          min: _min.toDouble(),
          max: _max.toDouble(),
          divisions: _max - _min,
          label: _limit.toString(),
          onChanged: (v) => setState(() {
            _limit = v.round();
            if (_target > _limit) _target = _limit;
          }),
          onChangeEnd: (_) => _commit(),
        ),
        hint(l10n.assistantEditContextWindowLimitDescription),
        const SizedBox(height: 6),
        hint(
          rolling
              ? l10n.assistantEditContextWindowLegacyHint
              : l10n.assistantEditContextWindowLegacyHint,
        ),
      ],
    );
  }
}
