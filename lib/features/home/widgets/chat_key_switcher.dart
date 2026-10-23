// Nova: pick which API key a multi-key provider uses, right from the chat
// input bar. The choice is the provider's "preferred key" (the same setting
// as in the key manager), so it is shared by every chat using that provider.
// If the chosen key fails, requests fall back to the automatic keys (see
// multi_key_dispatch.dart).
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/models/api_key_label.dart';
import '../../../core/models/api_keys.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/services/api_key_manager.dart';
import '../../../desktop/desktop_context_menu.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/action_sheet.dart';

/// Keys the user can choose for [modelId]: enabled keys that are known to
/// serve the model (all enabled keys when nothing is known yet).
List<ApiKeyConfig> switchableKeys(ProviderConfig cfg, String? modelId) {
  if (cfg.multiKeyEnabled != true || cfg.oauthProvider != null) return [];
  final enabled = [
    for (final k in cfg.apiKeys ?? const <ApiKeyConfig>[])
      if (k.isEnabled && k.status != ApiKeyStatus.disabled) k,
  ];
  if (modelId == null) return enabled;
  final forModel = ModelKeyGrouping.filterByModel(
    enabled,
    cfg.keyManagement,
    modelId,
  );
  return forModel.isEmpty ? enabled : forModel;
}

/// The hand-picked key when it is still selectable for [modelId], else null
/// (meaning keys are chosen automatically).
ApiKeyConfig? pinnedSwitchableKey(ProviderConfig cfg, String? modelId) {
  final id = cfg.keyManagement?.selectedKeyId;
  if (id == null) return null;
  for (final k in switchableKeys(cfg, modelId)) {
    if (k.id == id) return k;
  }
  return null;
}

/// Whether the chat input bar should offer the key switcher.
bool showsKeySwitcher(ProviderConfig? cfg, String? modelId) =>
    cfg != null && switchableKeys(cfg, modelId).length > 1;

String _keyLabel(ApiKeyConfig k) {
  final name = ApiKeyLabel.displayName(k.name, k.key);
  final badges = ApiKeyLabel.badges(k);
  return badges.isEmpty ? name : '$name  ${badges.join(' · ')}';
}

bool get _isDesktop =>
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.linux;

Future<void> showChatKeySwitcher(
  BuildContext context, {
  required String providerKey,
  required String? modelId,
  GlobalKey? anchorKey,
}) async {
  final settings = context.read<SettingsProvider>();
  final l10n = AppLocalizations.of(context)!;
  final cfg = settings.getProviderConfig(providerKey);
  final keys = switchableKeys(cfg, modelId);
  if (keys.isEmpty) return;
  final pinned = pinnedSwitchableKey(cfg, modelId);

  Future<void> choose(String? keyId) async {
    final latest = settings.getProviderConfig(providerKey);
    final km = latest.keyManagement ?? const KeyManagementConfig();
    if (km.selectedKeyId == keyId) return;
    await settings.setProviderConfig(
      providerKey,
      latest.copyWith(keyManagement: km.withSelectedKeyId(keyId)),
    );
  }

  final autoLabel = l10n.multiKeyPagePinnedKeyAuto;
  if (_isDesktop && anchorKey?.currentContext != null) {
    await showDesktopAnchoredMenu(
      context,
      anchorKey: anchorKey!,
      items: [
        DesktopContextMenuItem(
          icon: Lucide.Sparkles,
          label: autoLabel,
          checked: pinned == null,
          onTap: () => choose(null),
        ),
        for (final k in keys)
          DesktopContextMenuItem(
            icon: Lucide.KeyRound,
            label: _keyLabel(k),
            checked: pinned?.id == k.id,
            onTap: () => choose(k.id),
          ),
      ],
    );
    return;
  }
  await showMobileActionSheet(
    context,
    title: l10n.chatInputBarSwitchKeyHint,
    items: [
      ActionSheetItem(
        icon: pinned == null ? Lucide.Check : Lucide.Sparkles,
        label: autoLabel,
        onTap: () => choose(null),
      ),
      for (final k in keys)
        ActionSheetItem(
          icon: pinned?.id == k.id ? Lucide.Check : Lucide.KeyRound,
          label: _keyLabel(k),
          onTap: () => choose(k.id),
        ),
    ],
  );
}
