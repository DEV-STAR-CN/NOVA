// Nova: the three-button prompt used by the guides ("No / Don't show again /
// Yes"), built on the app's own dialog shell so it matches on every platform.
import 'package:flutter/material.dart';

import '../../../icons/lucide_adapter.dart';
import '../../settings/widgets/custom_theme_widgets.dart' show showAppDialog;
import '../../../shared/widgets/ios_tile_button.dart';
import '../../../theme/app_font_weights.dart';
import '../services/nova_prefs.dart' show NovaChoice;

export '../services/nova_prefs.dart' show NovaChoice;

/// Shows the prompt and returns the choice; tapping outside counts as
/// [NovaChoice.no].
Future<NovaChoice> showNovaChoiceDialog(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String body,
  required String noLabel,
  required String neverLabel,
  required String yesLabel,
}) async {
  final picked = await showAppDialog<NovaChoice>(
    context,
    maxWidth: 400,
    child: _NovaChoiceCard(
      icon: icon,
      title: title,
      body: body,
      noLabel: noLabel,
      neverLabel: neverLabel,
      yesLabel: yesLabel,
    ),
  );
  return picked ?? NovaChoice.no;
}

class _NovaChoiceCard extends StatelessWidget {
  const _NovaChoiceCard({
    required this.icon,
    required this.title,
    required this.body,
    required this.noLabel,
    required this.neverLabel,
    required this.yesLabel,
  });

  final IconData icon;
  final String title;
  final String body;
  final String noLabel;
  final String neverLabel;
  final String yesLabel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    void pick(NovaChoice c) => Navigator.of(context).pop(c);
    final buttons = [
      IosTileButton(
        icon: Lucide.X,
        label: noLabel,
        onTap: () => pick(NovaChoice.no),
      ),
      IosTileButton(
        icon: Lucide.EyeOff,
        label: neverLabel,
        onTap: () => pick(NovaChoice.never),
      ),
      IosTileButton(
        icon: Lucide.Check,
        label: yesLabel,
        backgroundColor: cs.primary,
        onTap: () => pick(NovaChoice.yes),
      ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 24, color: cs.primary),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 17,
              fontWeight: AppFontWeights.semibold,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              height: 1.45,
              color: cs.onSurface.withValues(alpha: 0.75),
            ),
          ),
          const SizedBox(height: 20),
          LayoutBuilder(
            builder: (context, c) {
              // Three buttons side by side need room; stack them when narrow
              // (yes first, so the main action stays under the thumb).
              if (c.maxWidth >= 330) {
                return Row(
                  children: [
                    for (var i = 0; i < buttons.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(child: buttons[i]),
                    ],
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final b in buttons.reversed) ...[
                    b,
                    if (b != buttons.first) const SizedBox(height: 8),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
