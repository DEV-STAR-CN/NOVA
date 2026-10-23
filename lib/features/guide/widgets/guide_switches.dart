// Nova: quick switches shown at the end of a guide, each bound to the real
// setting so flipping it here is the same as flipping it in Settings.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/providers/settings_provider.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_settings_rows.dart';
import '../../../shared/widgets/section_card.dart';
import '../services/nova_prefs.dart';

/// Multi-key mode of one provider.
class MultiKeyQuickSwitch extends StatelessWidget {
  const MultiKeyQuickSwitch({super.key, required this.providerKey});

  final String providerKey;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settings = context.watch<SettingsProvider>();
    final cfg = settings.getProviderConfig(providerKey);
    return SectionCard(
      children: [
        IosSwitchRow(
          icon: Lucide.KeyRound,
          label: l10n.novaGuideEnableMultiKey,
          subtitle: cfg.name,
          value: cfg.multiKeyEnabled == true,
          onChanged: (v) {
            final latest = settings.getProviderConfig(providerKey);
            settings.setProviderConfig(
              providerKey,
              latest.copyWith(multiKeyEnabled: v),
            );
          },
        ),
      ],
    );
  }
}

/// The global auto-retry switch.
class AutoRetryQuickSwitch extends StatelessWidget {
  const AutoRetryQuickSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settings = context.watch<SettingsProvider>();
    final options = settings.autoRetryOptions;
    return SectionCard(
      children: [
        IosSwitchRow(
          icon: Lucide.RefreshCw,
          label: l10n.autoRetryEnableLabel,
          value: options.enabled,
          onChanged: (v) => settings.setAutoRetryOptions(
            settings.autoRetryOptions.copyWith(enabled: v),
          ),
        ),
      ],
    );
  }
}

/// Permission to switch keys on overload errors (device-local).
class OverloadKeySwitchToggle extends StatelessWidget {
  const OverloadKeySwitchToggle({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final prefs = NovaPrefs.instance;
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) => IosSwitchRow(
        icon: Lucide.Shuffle,
        label: l10n.novaOverloadKeySwitchLabel,
        subtitle: l10n.novaOverloadKeySwitchSubtitle,
        value: prefs.allowOverloadKeySwitch,
        onChanged: prefs.setAllowOverloadKeySwitch,
      ),
    );
  }
}
