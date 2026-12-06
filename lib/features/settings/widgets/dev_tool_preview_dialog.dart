import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/simulated_badge.dart';
import '../../../theme/app_font_weights.dart';

/// Read-only preview of what a simulated tool would return.
///
/// The text is shown as plain selectable text: no URL detection, no tap
/// targets, so a prepared answer can never present a clickable fictional
/// source.
Future<void> showDevToolPreviewDialog(
  BuildContext context, {
  required String title,
  required List<({String label, String text})> sections,
}) {
  final l10n = AppLocalizations.of(context)!;
  final cs = Theme.of(context).colorScheme;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: AppFontWeights.emphasis,
              ),
            ),
          ),
          const SizedBox(width: 8),
          const SimulatedBadge(),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final section in sections) ...[
                Text(
                  section.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: AppFontWeights.semibold,
                    color: cs.onSurface.withValues(alpha: 0.65),
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(
                    section.text,
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Text(
                l10n.devToolsPreviewNote,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.4,
                  color: cs.onSurface.withValues(alpha: 0.55),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).maybePop(),
          child: Text(l10n.homePageCancel, style: TextStyle(color: cs.primary)),
        ),
      ],
    ),
  );
}
