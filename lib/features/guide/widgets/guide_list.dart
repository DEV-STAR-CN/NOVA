// Nova: body of Settings → Guides, shared by the mobile page and the desktop
// pane: every guide topic, then the prompt and permission settings.
import 'package:flutter/material.dart';

import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_settings_rows.dart';
import '../../../shared/widgets/section_card.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../../theme/app_font_weights.dart';
import '../pages/guide_doc_page.dart';
import '../services/guide_catalog.dart';
import '../services/nova_prefs.dart';
import 'guide_switches.dart';

class GuideList extends StatelessWidget {
  const GuideList({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    Widget header(String text, {bool first = false}) => Padding(
      padding: EdgeInsets.fromLTRB(12, first ? 2 : 12, 12, 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: AppFontWeights.semibold,
          color: cs.onSurface.withValues(alpha: 0.8),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header(l10n.novaGuideSectionTopics, first: true),
        SectionCard(
          children: [
            for (final topic in GuideTopic.values) ...[
              if (topic.index > 0) const IosRowDivider(),
              IosNavRow(
                icon: topic.icon,
                label: topic.title(l10n),
                subtitle: topic.subtitle(l10n),
                onTap: () => openGuideDoc(context, topic),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        header(l10n.novaGuideSectionPrompts),
        SectionCard(
          children: [
            const OverloadKeySwitchToggle(),
            const IosRowDivider(),
            IosNavRow(
              icon: Lucide.RotateCcw,
              label: l10n.novaGuideResetPrompts,
              subtitle: l10n.novaGuideResetPromptsSubtitle,
              onTap: () async {
                await NovaPrefs.instance.unmuteAll();
                if (!context.mounted) return;
                showAppSnackBar(
                  context,
                  message: l10n.novaGuideResetPromptsDone,
                  type: NotificationType.success,
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}
