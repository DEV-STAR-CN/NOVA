// Nova: the decision logic behind the relay and overload prompts.
//
// The flows take the dialog as a callback ([NovaAsk]) so the order of the
// questions, the "don't show again" bookkeeping and the settings they change
// can be tested without building any UI. The UI wiring lives in
// widgets/nova_prompts.dart.
import 'dart:async';

import '../../../core/services/api/multi_key_dispatch.dart';
import 'nova_prefs.dart';

/// Asks the user one [NovaPrompt] question.
typedef NovaAsk = Future<NovaChoice> Function(NovaPrompt prompt);

/// After a custom provider is added: "Are you using a relay?". Returns true
/// when the user said yes, i.e. the multi-key and auto-retry guides should
/// follow.
Future<bool> runRelayPromptFlow({
  required NovaPrefs prefs,
  required NovaAsk ask,
}) async {
  if (prefs.isMuted(NovaPrompt.relay)) return false;
  final choice = await ask(NovaPrompt.relay);
  if (choice == NovaChoice.never) await prefs.mute(NovaPrompt.relay);
  return choice == NovaChoice.yes;
}

/// A streamed reply has waited [slowReplyThreshold] without any output while
/// the first-token timeout is off: offer to turn it on. "No" is not asked
/// again until the app restarts ([askedThisSession]); "don't remind" mutes it
/// for good. Returns true when the user turned it on.
Future<bool> runSlowReplyPromptFlow({
  required NovaPrefs prefs,
  required NovaAsk ask,
  required bool timeoutEnabled,
  required Future<void> Function() enableTimeout,
}) async {
  if (timeoutEnabled ||
      SlowReplyPrompt.askedThisSession ||
      prefs.isMuted(NovaPrompt.slowReply)) {
    return false;
  }
  SlowReplyPrompt.askedThisSession = true;
  final choice = await ask(NovaPrompt.slowReply);
  if (choice == NovaChoice.never) await prefs.mute(NovaPrompt.slowReply);
  if (choice != NovaChoice.yes) return false;
  await enableTimeout();
  return true;
}

/// How long a streamed reply may stay silent before [runSlowReplyPromptFlow]
/// is offered.
const Duration slowReplyThreshold = Duration(seconds: 30);

class SlowReplyPrompt {
  static bool askedThisSession = false;
}

/// After a chat request fails with what looks like overload or rate
/// limiting:
///
/// 1. "Retry now?" — yes retries the failed reply ([retry]).
/// 2. "Try turning on auto-retry" — skipped when it is already on.
/// 3. "May Nova switch keys automatically?" — only when step 2 ended with
///    auto-retry on, the provider has keys to switch between, and the user
///    has not decided yet. Any answer is followed by [onKeySwitchAnswered]
///    (the "you can change this in Settings" notice).
Future<void> runOverloadPromptFlow({
  required Object error,
  required NovaPrefs prefs,
  required NovaAsk ask,
  required bool autoRetryEnabled,
  required bool canSwitchKeys,
  required Future<void> Function() retry,
  required Future<void> Function() enableAutoRetry,
  required void Function() onKeySwitchAnswered,
}) async {
  if (!isOverloadError(error) || prefs.isMuted(NovaPrompt.overload)) return;

  final first = await ask(NovaPrompt.overload);
  if (first == NovaChoice.never) await prefs.mute(NovaPrompt.overload);
  if (first != NovaChoice.yes) return;
  // Don't wait for the new reply before asking the follow-up questions.
  unawaited(retry());

  if (!autoRetryEnabled) {
    if (prefs.isMuted(NovaPrompt.autoRetry)) return;
    final second = await ask(NovaPrompt.autoRetry);
    if (second == NovaChoice.never) await prefs.mute(NovaPrompt.autoRetry);
    if (second != NovaChoice.yes) return;
    await enableAutoRetry();
  }

  if (!canSwitchKeys ||
      prefs.allowOverloadKeySwitch ||
      prefs.isMuted(NovaPrompt.keySwitch)) {
    return;
  }
  final third = await ask(NovaPrompt.keySwitch);
  if (third == NovaChoice.yes) await prefs.setAllowOverloadKeySwitch(true);
  if (third == NovaChoice.never) await prefs.mute(NovaPrompt.keySwitch);
  onKeySwitchAnswered();
}
