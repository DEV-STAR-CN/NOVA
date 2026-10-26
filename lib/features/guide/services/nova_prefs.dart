// Nova: device-local flags for the guides and prompts (welcome screen seen,
// "don't show again" choices) and the overload key-switch permission.
//
// These describe what this device has already shown, so they must not travel
// with backups. Upstream only lets an allowlist of files touch the device's
// local preference store, so main.dart hands a [NovaPrefsStore] over it to
// [NovaPrefs.attach], and every key is registered as local-only in
// BusinessKeyRegistry.localOnlyKeys (see [NovaPrefs.allKeys]).
import 'package:flutter/foundation.dart';

import '../../../core/services/api/multi_key_dispatch.dart';

/// Prompts the user can silence with "don't show / remind again".
enum NovaPrompt { relay, overload, autoRetry, keySwitch, slowReply }

/// An answer to a [NovaPrompt] question.
enum NovaChoice { no, never, yes }

/// Where [NovaPrefs] keeps its flags.
class NovaPrefsStore {
  const NovaPrefsStore({
    required this.getBool,
    required this.setBool,
    required this.remove,
  });

  /// Keeps values in memory only (tests, or before [NovaPrefs.attach]).
  factory NovaPrefsStore.memory() {
    final values = <String, bool>{};
    return NovaPrefsStore(
      getBool: (k) => values[k],
      setBool: (k, v) async => values[k] = v,
      remove: (k) async => values.remove(k),
    );
  }

  final bool? Function(String key) getBool;
  final Future<void> Function(String key, bool value) setBool;
  final Future<void> Function(String key) remove;
}

class NovaPrefs extends ChangeNotifier {
  NovaPrefs._();
  static final NovaPrefs instance = NovaPrefs._();

  static const _welcomeSeenKey = 'nova_welcome_seen_v1';
  static const _overloadSwitchKey = 'nova_overload_key_switch_v1';
  static String _mutedKey(NovaPrompt p) => 'nova_prompt_muted_${p.name}_v1';

  /// Every key this class writes; all must be local-only.
  static List<String> get allKeys => [
    _welcomeSeenKey,
    _overloadSwitchKey,
    for (final p in NovaPrompt.values) _mutedKey(p),
  ];

  NovaPrefsStore _store = NovaPrefsStore.memory();
  bool _welcomeSeen = false;
  bool _overloadSwitch = false;
  final Set<NovaPrompt> _muted = {};

  bool get welcomeSeen => _welcomeSeen;
  bool get allowOverloadKeySwitch => _overloadSwitch;
  bool isMuted(NovaPrompt p) => _muted.contains(p);

  /// Switches to [store] and reads the flags from it.
  void attach(NovaPrefsStore store) {
    _store = store;
    _welcomeSeen = store.getBool(_welcomeSeenKey) ?? false;
    _overloadSwitch = store.getBool(_overloadSwitchKey) ?? false;
    _muted
      ..clear()
      ..addAll(
        NovaPrompt.values.where((p) => store.getBool(_mutedKey(p)) ?? false),
      );
    KeyFallbackConfig.allowOverloadSwitch = _overloadSwitch;
    notifyListeners();
  }

  Future<void> setWelcomeSeen(bool v) async {
    _welcomeSeen = v;
    notifyListeners();
    await _store.setBool(_welcomeSeenKey, v);
  }

  Future<void> setAllowOverloadKeySwitch(bool v) async {
    _overloadSwitch = v;
    KeyFallbackConfig.allowOverloadSwitch = v;
    notifyListeners();
    await _store.setBool(_overloadSwitchKey, v);
  }

  Future<void> mute(NovaPrompt p) async {
    _muted.add(p);
    notifyListeners();
    await _store.setBool(_mutedKey(p), true);
  }

  /// Brings every silenced prompt back.
  Future<void> unmuteAll() async {
    _muted.clear();
    notifyListeners();
    for (final p in NovaPrompt.values) {
      await _store.remove(_mutedKey(p));
    }
  }
}
