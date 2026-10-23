// Nova: Settings → Guides on desktop. The button at the top right replays
// the first-launch welcome.
import 'package:flutter/material.dart';

import '../../features/guide/pages/nova_welcome_page.dart';
import '../../features/guide/widgets/guide_list.dart';
import '../../icons/lucide_adapter.dart' as lucide;
import '../../l10n/app_localizations.dart';
import '../../theme/app_font_weights.dart';

class DesktopGuidePane extends StatelessWidget {
  const DesktopGuidePane({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    return Container(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: ListView(
            children: [
              SizedBox(
                height: 36,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.novaGuidePageTitle,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: AppFontWeights.regular,
                          color: cs.onSurface.withValues(alpha: 0.9),
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => showNovaWelcome(context),
                      icon: Icon(
                        lucide.Lucide.Play,
                        size: 15,
                        color: cs.primary,
                      ),
                      label: Text(l10n.novaGuideReplayButton),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              const GuideList(),
            ],
          ),
        ),
      ),
    );
  }
}
