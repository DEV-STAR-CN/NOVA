// Nova: the entries listed under Settings → Guides. Each one has a markdown
// document under assets/guides/<lang>/ (Chinese for zh*, English otherwise).
import 'package:flutter/widgets.dart';

import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';

enum GuideTopic { multiKey, keySwitch, autoRetry, overload }

extension GuideTopicInfo on GuideTopic {
  IconData get icon => switch (this) {
    GuideTopic.multiKey => Lucide.KeyRound,
    GuideTopic.keySwitch => Lucide.Shuffle,
    GuideTopic.autoRetry => Lucide.RefreshCw,
    GuideTopic.overload => Lucide.Gauge,
  };

  String title(AppLocalizations l10n) => switch (this) {
    GuideTopic.multiKey => l10n.novaGuideMultiKeyTitle,
    GuideTopic.keySwitch => l10n.novaGuideKeySwitchTitle,
    GuideTopic.autoRetry => l10n.novaGuideAutoRetryTitle,
    GuideTopic.overload => l10n.novaGuideOverloadTitle,
  };

  String subtitle(AppLocalizations l10n) => switch (this) {
    GuideTopic.multiKey => l10n.novaGuideMultiKeySubtitle,
    GuideTopic.keySwitch => l10n.novaGuideKeySwitchSubtitle,
    GuideTopic.autoRetry => l10n.novaGuideAutoRetrySubtitle,
    GuideTopic.overload => l10n.novaGuideOverloadSubtitle,
  };

  String get _file => switch (this) {
    GuideTopic.multiKey => 'multi_key',
    GuideTopic.keySwitch => 'key_switch',
    GuideTopic.autoRetry => 'auto_retry',
    GuideTopic.overload => 'overload',
  };

  /// Asset path of the document for [locale].
  String assetPath(Locale locale) =>
      'assets/guides/${locale.languageCode == 'zh' ? 'zh' : 'en'}/$_file.md';
}
