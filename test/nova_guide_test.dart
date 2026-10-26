import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import 'package:Kelivo/core/database/business_settings_router.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/api/multi_key_dispatch.dart';
import 'package:Kelivo/features/guide/pages/nova_welcome_page.dart';
import 'package:Kelivo/features/guide/services/guide_catalog.dart';
import 'package:Kelivo/features/guide/services/nova_prefs.dart';
import 'package:Kelivo/features/guide/services/nova_prompt_flows.dart';
import 'package:Kelivo/features/guide/widgets/nova_choice_dialog.dart';
import 'package:Kelivo/l10n/app_localizations.dart';

import 'support/business_test_harness.dart';

ProviderConfig _cfg(String key) => ProviderConfig(
  id: key,
  enabled: true,
  name: key,
  apiKey: key,
  baseUrl: 'https://example.test/v1',
  providerType: ProviderKind.openai,
);

/// Fresh prefs for each test (NovaPrefs is a process-wide singleton).
Future<NovaPrefs> _prefs([NovaPrefsStore? store]) async {
  NovaPrefs.instance.attach(store ?? NovaPrefsStore.memory());
  return NovaPrefs.instance;
}

/// Records the overload flow's questions and side effects.
class _OverloadRun {
  _OverloadRun(this.answers);

  final Map<NovaPrompt, NovaChoice> answers;
  final asked = <NovaPrompt>[];
  var retried = 0;
  var autoRetryEnabled = 0;
  var toasts = 0;

  Future<void> run(
    NovaPrefs prefs, {
    Object error = 'HTTP 500: 上游负载已饱和',
    bool autoRetryOn = false,
    bool canSwitchKeys = true,
  }) => runOverloadPromptFlow(
    error: error,
    prefs: prefs,
    ask: (p) async {
      asked.add(p);
      return answers[p] ?? NovaChoice.no;
    },
    autoRetryEnabled: autoRetryOn,
    canSwitchKeys: canSwitchKeys,
    retry: () async => retried++,
    enableAutoRetry: () async => autoRetryEnabled++,
    onKeySwitchAnswered: () => toasts++,
  );
}

/// The welcome screen's background glow loops forever, so pumpAndSettle
/// would never return; advance a fixed amount of time instead.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('isOverloadError', () {
    test('matches the overload phrases, case-insensitively', () {
      expect(isOverloadError(Exception('当前并发过高')), isTrue);
      expect(isOverloadError(Exception('请求过于频繁')), isTrue);
      expect(isOverloadError(Exception('HTTP 429')), isTrue);
      expect(isOverloadError(Exception('Rate LIMIT reached')), isTrue);
      expect(isOverloadError(Exception('上游负载已饱和')), isTrue);
    });

    test('ignores unrelated errors and user cancels', () {
      expect(isOverloadError(Exception('HTTP 401 invalid api key')), isFalse);
      expect(isOverloadError(Exception('HTTP 500 boom')), isFalse);
      expect(isOverloadError(http.ClientException('cancelled')), isFalse);
    });
  });

  group('withKeyFallback overload switch', () {
    final configs = [_cfg('first'), _cfg('second')];

    Future<List<String>> tried({required bool allow}) async {
      final seen = <String>[];
      final stream = withKeyFallback<String>(configs, (c) async* {
        seen.add(c.apiKey);
        if (c.apiKey == 'first') throw Exception('HTTP 500: 上游负载已饱和');
        yield 'ok';
      }, allowOverloadSwitch: allow);
      try {
        await stream.toList();
      } catch (_) {}
      return seen;
    }

    test('without permission an overload error stays on the key', () async {
      expect(await tried(allow: false), ['first']);
    });

    test('with permission an overload error moves to the next key', () async {
      expect(await tried(allow: true), ['first', 'second']);
    });

    test('the default follows the saved permission', () async {
      final prefs = await _prefs();
      await prefs.setAllowOverloadKeySwitch(true);
      expect(KeyFallbackConfig.allowOverloadSwitch, isTrue);
      final seen = <String>[];
      await withKeyFallback<String>(configs, (c) async* {
        seen.add(c.apiKey);
        if (c.apiKey == 'first') throw Exception('并发过高');
        yield 'ok';
      }).toList();
      expect(seen, ['first', 'second']);
      await prefs.setAllowOverloadKeySwitch(false);
      expect(KeyFallbackConfig.allowOverloadSwitch, isFalse);
    });
  });

  group('NovaPrefs', () {
    test('every key is local-only, so it never goes into backups', () {
      for (final key in NovaPrefs.allKeys) {
        expect(
          BusinessKeyRegistry.classify(key),
          BusinessKeyDisposition.localOnly,
          reason: key,
        );
      }
    });

    test('flags persist and reload', () async {
      final store = NovaPrefsStore.memory();
      var prefs = await _prefs(store);
      expect(prefs.welcomeSeen, isFalse);
      await prefs.setWelcomeSeen(true);
      await prefs.mute(NovaPrompt.overload);
      await prefs.setAllowOverloadKeySwitch(true);

      prefs = await _prefs(store);
      expect(prefs.welcomeSeen, isTrue);
      expect(prefs.isMuted(NovaPrompt.overload), isTrue);
      expect(prefs.isMuted(NovaPrompt.relay), isFalse);
      expect(prefs.allowOverloadKeySwitch, isTrue);
    });

    test('unmuteAll brings every prompt back, permission untouched', () async {
      final store = NovaPrefsStore.memory();
      var prefs = await _prefs(store);
      await prefs.setAllowOverloadKeySwitch(true);
      for (final p in NovaPrompt.values) {
        await prefs.mute(p);
      }
      await prefs.unmuteAll();
      prefs = await _prefs(store);
      expect(NovaPrompt.values.where(prefs.isMuted), isEmpty);
      expect(prefs.allowOverloadKeySwitch, isTrue);
    });
  });

  group('relay prompt flow', () {
    test('yes asks for the guides', () async {
      final prefs = await _prefs();
      expect(
        await runRelayPromptFlow(
          prefs: prefs,
          ask: (_) async => NovaChoice.yes,
        ),
        isTrue,
      );
    });

    test("don't show again silences it for good", () async {
      final prefs = await _prefs();
      expect(
        await runRelayPromptFlow(
          prefs: prefs,
          ask: (_) async => NovaChoice.never,
        ),
        isFalse,
      );
      var asked = false;
      await runRelayPromptFlow(
        prefs: prefs,
        ask: (_) async {
          asked = true;
          return NovaChoice.yes;
        },
      );
      expect(asked, isFalse);
    });
  });

  group('slow reply prompt flow', () {
    setUp(() => SlowReplyPrompt.askedThisSession = false);

    Future<(bool, int, int)> run(
      NovaPrefs prefs,
      NovaChoice answer, {
      bool timeoutOn = false,
    }) async {
      var asked = 0;
      var enabled = 0;
      final result = await runSlowReplyPromptFlow(
        prefs: prefs,
        ask: (_) async {
          asked++;
          return answer;
        },
        timeoutEnabled: timeoutOn,
        enableTimeout: () async => enabled++,
      );
      return (result, asked, enabled);
    }

    test('yes turns the timeout on', () async {
      expect(await run(await _prefs(), NovaChoice.yes), (true, 1, 1));
    });

    test('not asked when the timeout is already on', () async {
      expect(await run(await _prefs(), NovaChoice.yes, timeoutOn: true), (
        false,
        0,
        0,
      ));
    });

    test('no is not asked again until the app restarts', () async {
      final prefs = await _prefs();
      expect(await run(prefs, NovaChoice.no), (false, 1, 0));
      expect(await run(prefs, NovaChoice.yes), (false, 0, 0));
      SlowReplyPrompt.askedThisSession = false; // app restarted
      expect(await run(prefs, NovaChoice.yes), (true, 1, 1));
    });

    test("don't remind silences it for good", () async {
      final prefs = await _prefs();
      await run(prefs, NovaChoice.never);
      SlowReplyPrompt.askedThisSession = false;
      expect(await run(prefs, NovaChoice.yes), (false, 0, 0));
      expect(prefs.isMuted(NovaPrompt.slowReply), isTrue);
    });
  });

  group('overload prompt flow', () {
    test('unrelated errors ask nothing', () async {
      final run = _OverloadRun({});
      await run.run(await _prefs(), error: 'HTTP 401 invalid api key');
      expect(run.asked, isEmpty);
    });

    test('no stops after the first question without retrying', () async {
      final run = _OverloadRun({NovaPrompt.overload: NovaChoice.no});
      await run.run(await _prefs());
      expect(run.asked, [NovaPrompt.overload]);
      expect(run.retried, 0);
    });

    test("don't remind silences the first question", () async {
      final prefs = await _prefs();
      await _OverloadRun({NovaPrompt.overload: NovaChoice.never}).run(prefs);
      final again = _OverloadRun({});
      await again.run(prefs);
      expect(again.asked, isEmpty);
    });

    test('yes retries, then offers auto-retry; no there ends it', () async {
      final run = _OverloadRun({
        NovaPrompt.overload: NovaChoice.yes,
        NovaPrompt.autoRetry: NovaChoice.no,
      });
      await run.run(await _prefs());
      expect(run.retried, 1);
      expect(run.asked, [NovaPrompt.overload, NovaPrompt.autoRetry]);
      expect(run.autoRetryEnabled, 0);
      expect(run.toasts, 0);
    });

    test('full chain: enable auto-retry, allow key switch, notice', () async {
      final prefs = await _prefs();
      final run = _OverloadRun({
        NovaPrompt.overload: NovaChoice.yes,
        NovaPrompt.autoRetry: NovaChoice.yes,
        NovaPrompt.keySwitch: NovaChoice.yes,
      });
      await run.run(prefs);
      expect(run.asked, [
        NovaPrompt.overload,
        NovaPrompt.autoRetry,
        NovaPrompt.keySwitch,
      ]);
      expect(run.autoRetryEnabled, 1);
      expect(prefs.allowOverloadKeySwitch, isTrue);
      expect(run.toasts, 1);
    });

    test('declining the key switch still shows the notice', () async {
      final prefs = await _prefs();
      final run = _OverloadRun({
        NovaPrompt.overload: NovaChoice.yes,
        NovaPrompt.keySwitch: NovaChoice.no,
      });
      await run.run(prefs, autoRetryOn: true);
      expect(run.asked, [NovaPrompt.overload, NovaPrompt.keySwitch]);
      expect(prefs.allowOverloadKeySwitch, isFalse);
      expect(run.toasts, 1);
    });

    test('auto-retry already on skips straight to the key question', () async {
      final run = _OverloadRun({NovaPrompt.overload: NovaChoice.yes});
      await run.run(await _prefs(), autoRetryOn: true);
      expect(run.asked, [NovaPrompt.overload, NovaPrompt.keySwitch]);
    });

    test('no keys to switch, or already allowed: no key question', () async {
      final none = _OverloadRun({NovaPrompt.overload: NovaChoice.yes});
      await none.run(await _prefs(), autoRetryOn: true, canSwitchKeys: false);
      expect(none.asked, [NovaPrompt.overload]);
      expect(none.toasts, 0);

      final prefs = await _prefs();
      await prefs.setAllowOverloadKeySwitch(true);
      final allowed = _OverloadRun({NovaPrompt.overload: NovaChoice.yes});
      await allowed.run(prefs, autoRetryOn: true);
      expect(allowed.asked, [NovaPrompt.overload]);
    });
  });

  group('guide documents', () {
    test('every topic has a Chinese and an English document', () {
      for (final topic in GuideTopic.values) {
        for (final locale in const [Locale('zh'), Locale('en')]) {
          final path = topic.assetPath(locale);
          expect(File(path).existsSync(), isTrue, reason: path);
          expect(File(path).readAsStringSync().trim(), isNotEmpty);
        }
      }
      expect(
        GuideTopic.multiKey.assetPath(const Locale('zh', 'TW')),
        'assets/guides/zh/multi_key.md',
      );
      expect(
        GuideTopic.multiKey.assetPath(const Locale('de')),
        'assets/guides/en/multi_key.md',
      );
    });
  });

  group('widgets', () {
    Widget app(Widget home) {
      final settings = SettingsProvider(createBusinessTestPreferences());
      addTearDown(settings.dispose);
      return ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      );
    }

    testWidgets('choice dialog returns the tapped answer', (tester) async {
      NovaChoice? got;
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                got = await showNovaChoiceDialog(
                  context,
                  icon: Icons.info,
                  title: 'T',
                  body: 'B',
                  noLabel: '否',
                  neverLabel: '不再提醒',
                  yesLabel: '是',
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('不再提醒'));
      await tester.pumpAndSettle();
      expect(got, NovaChoice.never);
    });

    testWidgets('first launch: newbie path ends on the welcome page', (
      tester,
    ) async {
      final prefs = await _prefs();
      await tester.pumpWidget(
        app(const NovaWelcomeGate(child: Scaffold(body: Text('home')))),
      );
      await _settle(tester);
      expect(find.text('我是新手'), findsOneWidget);
      expect(find.text('进入 NOVA 引导'), findsOneWidget);
      expect(find.text("You're SuperNova"), findsOneWidget);

      await tester.tap(find.text('我是新手'));
      await _settle(tester);
      expect(find.text('一切就绪'), findsOneWidget);
      expect(prefs.welcomeSeen, isFalse);

      await tester.tap(find.text('开始使用 Nova'));
      await _settle(tester);
      expect(find.text('home'), findsOneWidget);
      expect(find.text('一切就绪'), findsNothing);
      expect(prefs.welcomeSeen, isTrue);
    });

    testWidgets('veteran closes it, and it does not come back', (tester) async {
      final prefs = await _prefs();
      await tester.pumpWidget(
        app(const NovaWelcomeGate(child: Scaffold(body: Text('home')))),
      );
      await _settle(tester);
      await tester.tap(find.text('我是老手'));
      await _settle(tester);
      expect(prefs.welcomeSeen, isTrue);
      expect(find.text('我是老手'), findsNothing);

      await tester.pumpWidget(
        app(const NovaWelcomeGate(child: Scaffold(body: Text('home again')))),
      );
      await _settle(tester);
      expect(find.text('我是老手'), findsNothing);
    });
  });
}
