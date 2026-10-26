// Nova: UI entry points for the relay and overload prompts and the guides
// they lead to. Callers only need one line each (see providers_page.dart,
// providers_pane.dart and home_page_controller.dart).
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/models/api_keys.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/snackbar.dart';
import '../services/nova_prefs.dart';
import '../services/nova_prompt_flows.dart';
import 'guide_flow_dialog.dart';
import 'guide_switches.dart';
import 'nova_choice_dialog.dart';

Future<NovaChoice> _ask(BuildContext context, NovaPrompt prompt) {
  final l10n = AppLocalizations.of(context)!;
  final (icon, title, body, yes, never) = switch (prompt) {
    NovaPrompt.relay => (
      Lucide.Network,
      l10n.novaRelayPromptTitle,
      l10n.novaRelayPromptBody,
      l10n.novaPromptYes,
      l10n.novaPromptNeverShow,
    ),
    NovaPrompt.overload => (
      Lucide.Gauge,
      l10n.novaOverloadPromptTitle,
      l10n.novaOverloadPromptBody,
      l10n.novaPromptYes,
      l10n.novaPromptNeverRemind,
    ),
    NovaPrompt.autoRetry => (
      Lucide.RefreshCw,
      l10n.settingsPageAutoRetry,
      l10n.novaAutoRetryPromptBody,
      l10n.novaPromptYes,
      l10n.novaPromptNeverRemind,
    ),
    NovaPrompt.keySwitch => (
      Lucide.Shuffle,
      l10n.novaKeySwitchPromptTitle,
      l10n.novaKeySwitchPromptBody,
      l10n.novaPromptAuthorize,
      l10n.novaPromptNeverRemind,
    ),
    NovaPrompt.slowReply => (
      Lucide.Hourglass,
      l10n.novaSlowReplyPromptTitle,
      l10n.novaSlowReplyPromptBody,
      l10n.novaPromptYes,
      l10n.novaPromptNeverRemind,
    ),
  };
  return showNovaChoiceDialog(
    context,
    icon: icon,
    title: title,
    body: body,
    noLabel: l10n.novaPromptNo,
    neverLabel: never,
    yesLabel: yes,
  );
}

Future<void> showMultiKeyGuideFlow(BuildContext context, String providerKey) {
  final l10n = AppLocalizations.of(context)!;
  return showGuideFlow(
    context,
    title: l10n.novaGuideMultiKeyTitle,
    steps: [
      GuideStep(
        icon: Lucide.KeyRound,
        title: l10n.novaGuideMultiKeyStep1Title,
        body: l10n.novaGuideMultiKeyStep1Body,
      ),
      GuideStep(
        icon: Lucide.Bookmark,
        title: l10n.novaGuideMultiKeyStep2Title,
        body: l10n.novaGuideMultiKeyStep2Body,
      ),
      GuideStep(
        icon: Lucide.Shuffle,
        title: l10n.novaGuideMultiKeyStep3Title,
        body: l10n.novaGuideMultiKeyStep3Body,
      ),
    ],
    finalAction: MultiKeyQuickSwitch(providerKey: providerKey),
  );
}

Future<void> showAutoRetryGuideFlow(BuildContext context) {
  final l10n = AppLocalizations.of(context)!;
  return showGuideFlow(
    context,
    title: l10n.novaGuideAutoRetryTitle,
    steps: [
      GuideStep(
        icon: Lucide.RefreshCw,
        title: l10n.novaGuideAutoRetryStep1Title,
        body: l10n.novaGuideAutoRetryStep1Body,
      ),
      GuideStep(
        icon: Lucide.Gauge,
        title: l10n.novaGuideAutoRetryStep2Title,
        body: l10n.novaGuideAutoRetryStep2Body,
      ),
    ],
    finalAction: const AutoRetryQuickSwitch(),
  );
}

/// After the user adds a provider by hand (not OAuth): ask whether it is a
/// relay and, if so, walk through the multi-key and auto-retry guides.
Future<void> maybeShowRelayPrompt(
  BuildContext context,
  String providerKey,
) async {
  final cfg = context.read<SettingsProvider>().getProviderConfig(providerKey);
  if (cfg.isOAuth) return;
  final wantsGuides = await runRelayPromptFlow(
    prefs: NovaPrefs.instance,
    ask: (p) => _ask(context, p),
  );
  if (!wantsGuides || !context.mounted) return;
  await showMultiKeyGuideFlow(context, providerKey);
  if (!context.mounted) return;
  await showAutoRetryGuideFlow(context);
}

bool _overloadFlowRunning = false;

/// After a chat request fails: when the error looks like overload or rate
/// limiting, offer a quick retry and the related settings.
Future<void> maybeShowOverloadPrompt(
  BuildContext context, {
  required Object error,
  required String? providerKey,
  required Future<void> Function() retry,
}) async {
  // One chain at a time: a retry that fails again must not stack dialogs.
  if (_overloadFlowRunning) return;
  _overloadFlowRunning = true;
  try {
    final settings = context.read<SettingsProvider>();
    await runOverloadPromptFlow(
      error: error,
      prefs: NovaPrefs.instance,
      ask: (p) =>
          context.mounted ? _ask(context, p) : Future.value(NovaChoice.no),
      autoRetryEnabled: settings.autoRetryOptions.enabled,
      canSwitchKeys:
          providerKey != null &&
          _hasKeysToSwitch(settings.getProviderConfig(providerKey)),
      retry: retry,
      enableAutoRetry: () => settings.setAutoRetryOptions(
        settings.autoRetryOptions.copyWith(enabled: true),
      ),
      onKeySwitchAnswered: () {
        if (!context.mounted) return;
        showAppSnackBar(
          context,
          message: AppLocalizations.of(context)!.novaKeySwitchToast,
          type: NotificationType.info,
        );
      },
    );
  } finally {
    _overloadFlowRunning = false;
  }
}

/// A streamed reply has been silent for [slowReplyThreshold]: recommend the
/// first-token timeout (see runSlowReplyPromptFlow).
Future<void> maybeShowSlowReplyPrompt(BuildContext context) async {
  final settings = context.read<SettingsProvider>();
  final enabled = await runSlowReplyPromptFlow(
    prefs: NovaPrefs.instance,
    ask: (p) =>
        context.mounted ? _ask(context, p) : Future.value(NovaChoice.no),
    timeoutEnabled: settings.autoRetryOptions.firstOutputTimeoutEnabled,
    enableTimeout: () => settings.setAutoRetryOptions(
      settings.autoRetryOptions.copyWith(firstOutputTimeoutEnabled: true),
    ),
  );
  if (!enabled || !context.mounted) return;
  showAppSnackBar(
    context,
    message: AppLocalizations.of(context)!.novaSlowReplyEnabledToast,
    type: NotificationType.info,
  );
}

bool _hasKeysToSwitch(ProviderConfig cfg) =>
    cfg.multiKeyEnabled == true &&
    !cfg.isOAuth &&
    (cfg.apiKeys ?? const <ApiKeyConfig>[])
            .where((k) => k.isEnabled && k.status != ApiKeyStatus.disabled)
            .length >
        1;
