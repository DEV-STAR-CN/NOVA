// Nova: Settings → Image services on desktop.
import 'package:flutter/material.dart';

import '../../features/image_gen/widgets/image_gen_services_section.dart';

class DesktopImageGenServicesPane extends StatelessWidget {
  const DesktopImageGenServicesPane({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: const CustomScrollView(
            slivers: [ImageGenServicesSection(desktop: true)],
          ),
        ),
      ),
    );
  }
}
