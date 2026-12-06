import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/app_font_weights.dart';

/// Marks a developer-only entry whose result is simulated, never a real
/// provider answer.
///
/// The label is UI-only: it is never part of a tool declaration or a model
/// payload.
class SimulatedBadge extends StatelessWidget {
  const SimulatedBadge({super.key, this.compact = false});

  /// Smaller padding for popover rows.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.tertiary.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 4 : 5,
          vertical: compact ? 1 : 2,
        ),
        child: Text(
          l10n.devToolsSimulated,
          style: TextStyle(
            fontSize: compact ? 9 : 10,
            fontWeight: AppFontWeights.semibold,
            color: cs.tertiary,
          ),
        ),
      ),
    );
  }
}
