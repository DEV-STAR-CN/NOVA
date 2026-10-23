// Nova: a short step-by-step guide shown as a dialog. The last step carries a
// quick switch (e.g. "turn on multi-key mode") so the user can act on the
// guide without hunting for the setting.
import 'package:flutter/material.dart';

import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_tile_button.dart';
import '../../../theme/app_font_weights.dart';
import '../../settings/widgets/custom_theme_widgets.dart' show showAppDialog;

class GuideStep {
  const GuideStep({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;
}

Future<void> showGuideFlow(
  BuildContext context, {
  required String title,
  required List<GuideStep> steps,
  required Widget finalAction,
}) {
  assert(steps.isNotEmpty);
  return showAppDialog<void>(
    context,
    maxWidth: 440,
    dismissible: false,
    child: _GuideFlowCard(title: title, steps: steps, finalAction: finalAction),
  );
}

class _GuideFlowCard extends StatefulWidget {
  const _GuideFlowCard({
    required this.title,
    required this.steps,
    required this.finalAction,
  });

  final String title;
  final List<GuideStep> steps;
  final Widget finalAction;

  @override
  State<_GuideFlowCard> createState() => _GuideFlowCardState();
}

class _GuideFlowCardState extends State<_GuideFlowCard> {
  int _index = 0;
  bool _forward = true;

  bool get _isLast => _index == widget.steps.length - 1;

  void _go(int delta) {
    setState(() {
      _forward = delta > 0;
      _index = (_index + delta).clamp(0, widget.steps.length - 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final step = widget.steps[_index];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: AppFontWeights.medium,
                    color: cs.primary,
                  ),
                ),
              ),
              Text(
                '${_index + 1} / ${widget.steps.length}',
                style: TextStyle(
                  fontSize: 12,
                  color: cs.onSurface.withValues(alpha: 0.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, anim) {
              final incoming = child.key == ValueKey(_index);
              final dx = (incoming == _forward) ? 0.08 : -0.08;
              return FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween(
                    begin: Offset(dx, 0),
                    end: Offset.zero,
                  ).animate(anim),
                  child: child,
                ),
              );
            },
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topCenter,
              children: [...previous, ?current],
            ),
            child: _StepView(key: ValueKey(_index), step: step),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: _isLast
                ? Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: widget.finalAction,
                  )
                : const SizedBox(width: double.infinity),
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < widget.steps.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: i == _index ? 18 : 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: i == _index
                        ? cs.primary
                        : cs.onSurface.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _index == 0
                    ? const SizedBox.shrink()
                    : IosTileButton(
                        icon: Lucide.ArrowLeft,
                        label: l10n.novaGuideBack,
                        onTap: () => _go(-1),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: IosTileButton(
                  icon: _isLast ? Lucide.Check : Lucide.ArrowRight,
                  label: _isLast ? l10n.novaGuideDone : l10n.novaGuideNext,
                  backgroundColor: cs.primary,
                  onTap: _isLast
                      ? () => Navigator.of(context).pop()
                      : () => _go(1),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StepView extends StatelessWidget {
  const _StepView({super.key, required this.step});

  final GuideStep step;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                cs.primary.withValues(alpha: 0.22),
                cs.tertiary.withValues(alpha: 0.14),
              ],
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(step.icon, size: 26, color: cs.primary),
        ),
        const SizedBox(height: 14),
        Text(
          step.title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 17,
            fontWeight: AppFontWeights.semibold,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          step.body,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            height: 1.5,
            color: cs.onSurface.withValues(alpha: 0.75),
          ),
        ),
      ],
    );
  }
}
