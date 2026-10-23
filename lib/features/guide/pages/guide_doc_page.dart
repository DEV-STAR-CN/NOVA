// Nova: one guide document (markdown from assets/guides), with the matching
// quick switch underneath when the topic has one. Mobile pushes it as a page;
// desktop shows it in a dialog.
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_tactile.dart';
import '../../../shared/markdown/markdown_with_code_highlight.dart';
import '../../../shared/widgets/section_card.dart';
import '../../settings/widgets/custom_theme_widgets.dart'
    show AppDialogHeader, showAppDialog;
import '../services/guide_catalog.dart';
import '../widgets/guide_switches.dart';

bool get _isDesktop =>
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.linux;

Future<void> openGuideDoc(BuildContext context, GuideTopic topic) {
  if (_isDesktop) {
    final l10n = AppLocalizations.of(context)!;
    return showAppDialog<void>(
      context,
      maxWidth: 640,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppDialogHeader(title: topic.title(l10n)),
          Flexible(child: GuideDocView(topic: topic)),
        ],
      ),
    );
  }
  return Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => GuideDocPage(topic: topic)));
}

class GuideDocPage extends StatelessWidget {
  const GuideDocPage({super.key, required this.topic});

  final GuideTopic topic;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        leading: Tooltip(
          message: l10n.settingsPageBackButton,
          child: IosIconButton(
            icon: Lucide.ArrowLeft,
            color: cs.onSurface,
            size: 22,
            minSize: 44,
            semanticLabel: l10n.settingsPageBackButton,
            onTap: () => Navigator.of(context).maybePop(),
          ),
        ),
        title: Text(topic.title(l10n)),
      ),
      body: GuideDocView(topic: topic),
    );
  }
}

class GuideDocView extends StatefulWidget {
  const GuideDocView({super.key, required this.topic});

  final GuideTopic topic;

  @override
  State<GuideDocView> createState() => _GuideDocViewState();
}

class _GuideDocViewState extends State<GuideDocView> {
  Future<String>? _doc;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _doc ??= rootBundle.loadString(
      widget.topic.assetPath(Localizations.localeOf(context)),
    );
  }

  Widget? _action() => switch (widget.topic) {
    GuideTopic.autoRetry => const AutoRetryQuickSwitch(),
    GuideTopic.overload => const SectionCard(
      children: [OverloadKeySwitchToggle()],
    ),
    GuideTopic.multiKey || GuideTopic.keySwitch => null,
  };

  @override
  Widget build(BuildContext context) {
    final baseStyle = TextStyle(
      fontSize: _isDesktop ? 14.0 : 15.7,
      height: 1.5,
    );
    final action = _action();
    return FutureBuilder<String>(
      future: _doc,
      builder: (context, snap) {
        if (snap.hasError) {
          return Padding(
            padding: const EdgeInsets.all(32),
            child: Center(child: Text('${snap.error}')),
          );
        }
        if (!snap.hasData) {
          return const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SelectionArea(
                child: DefaultTextStyle.merge(
                  style: baseStyle,
                  child: MarkdownWithCodeHighlight(
                    text: snap.data!,
                    useBlockRendering: true,
                    baseStyle: baseStyle,
                  ),
                ),
              ),
              if (action != null) ...[const SizedBox(height: 16), action],
            ],
          ),
        );
      },
    );
  }
}
