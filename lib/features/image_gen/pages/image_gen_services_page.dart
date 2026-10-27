// Nova: Settings → Image services on phones.
import 'package:flutter/material.dart';

import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../settings/widgets/voice_service_widgets.dart';
import '../widgets/image_gen_services_section.dart';

class ImageGenServicesPage extends StatelessWidget {
  const ImageGenServicesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        leading: VoiceServicePageIconButton(
          icon: Lucide.ArrowLeft,
          tooltip: l10n.novaImageServicesCancelAction,
          onTap: () => Navigator.of(context).maybePop(),
        ),
        title: Text(l10n.novaImageServicesTitle),
      ),
      body: const SafeArea(
        top: false,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: ImageGenServicesSection(),
            ),
          ],
        ),
      ),
    );
  }
}
