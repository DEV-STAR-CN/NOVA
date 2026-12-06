import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/core/models/translation_language.dart';
import 'package:Kelivo/core/providers/assistant_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/desktop/desktop_translate_page.dart';
import 'package:Kelivo/features/translate/pages/translate_page.dart';
import 'package:Kelivo/features/translate/widgets/translation_output.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:Kelivo/shared/widgets/ios_tactile.dart';
import 'package:Kelivo/shared/widgets/snackbar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markstream/markstream.dart';
import 'package:provider/provider.dart';

import '../../support/business_test_harness.dart';
import '../../support/markdown_render_helpers.dart';

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  final elapsed = Stopwatch()..start();
  while (elapsed.elapsed < const Duration(seconds: 5)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    if (ready()) return;
  }
  fail('The translation did not reach the expected state.');
}

Future<void> _sendDelta(HttpResponse response, String text) async {
  response.write(
    'data: ${jsonEncode({
      'choices': [
        {
          'index': 0,
          'delta': {'content': text},
        },
      ],
    })}\n\n',
  );
  await response.flush();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final desktop in [false, true]) {
    testWidgets(
      '${desktop ? 'desktop' : 'mobile'} translation renders streaming math '
      'and copies original text after completion and cancellation',
      (tester) async {
        debugDefaultTargetPlatformOverride = desktop
            ? TargetPlatform.windows
            : TargetPlatform.android;
        try {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = desktop
              ? const Size(1100, 800)
              : const Size(390, 844);
          addTearDown(tester.view.reset);

          final previousHttp = HttpOverrides.current;
          HttpOverrides.global = null;
          addTearDown(() => HttpOverrides.global = previousHttp);
          late HttpServer server;
          late StreamIterator<HttpRequest> requests;
          late SettingsProvider settings;
          late AssistantProvider assistants;
          final custom = LanguageOption.custom(
            'Português (Brasil)',
            flag: '🇧🇷',
          );
          await tester.runAsync(() async {
            server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
            requests = StreamIterator(server);
            addTearDown(() => requests.cancel());
            addTearDown(() => server.close(force: true));
            final harness = await createBusinessTestHarness();
            settings = SettingsProvider(harness.preferences);
            assistants = AssistantProvider(preferences: harness.preferences);
            addTearDown(settings.dispose);
            addTearDown(assistants.dispose);
            await Future.wait([settings.loaded, assistants.loaded]);
            await settings.setRequestLogEnabled(false);
            await settings.setTranslationLanguages(
              visibleCodes: [
                for (final language in supportedLanguages) language.code,
                custom.code,
              ],
              customLanguages: [custom],
            );
            await settings.setProviderConfig(
              'translation-test',
              ProviderConfig(
                id: 'translation-test',
                name: 'Translation test',
                enabled: true,
                apiKey: 'test-key',
                baseUrl: 'http://127.0.0.1:${server.port}/v1',
                providerType: ProviderKind.openai,
                models: const [
                  'translation-model',
                  'chat-fallback',
                  'gpt-image-2',
                ],
                modelOverrides: const {
                  'gpt-image-2': {'type': 'image'},
                },
              ),
            );
            await settings.setCurrentModel('translation-test', 'chat-fallback');
            final assistantId = await assistants.addAssistant(
              name: 'Translation assistant',
            );
            await assistants.setCurrentAssistant(assistantId);
            await assistants.updateAssistant(
              assistants.currentAssistant!.copyWith(
                chatModelProvider: 'translation-test',
                chatModelId: 'gpt-image-2',
              ),
            );
            if (desktop) {
              await settings.setTranslateModel(
                'translation-test',
                'translation-model',
              );
            }
          });

          String? copied;
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async {
              if (call.method == 'Clipboard.setData') {
                copied = (call.arguments as Map)['text'] as String;
              }
              return null;
            },
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null),
          );

          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider.value(value: settings),
                ChangeNotifierProvider.value(value: assistants),
              ],
              child: MaterialApp(
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: desktop
                    ? const DesktopTranslatePage()
                    : const TranslatePage(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Translated result appears here…'), findsOneWidget);

          final sourceField = find.byKey(const Key('translate-source-field'));
          final instructionField = find.byKey(
            const Key('translate-instruction-field'),
          );

          // Nothing stored yet: both pages start on the automatic pair.
          expect(settings.translateTargetLang, isNull);

          Future<void> selectTarget(Finder option) async {
            await tester.tap(find.byKey(const Key('translate-target-trigger')));
            await tester.pumpAndSettle();
            if (desktop) {
              await tester.scrollUntilVisible(
                option,
                150,
                scrollable: find.descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                ),
              );
            } else {
              await tester.ensureVisible(option);
            }
            await tester.pumpAndSettle();
            await tester.tap(option);
            await tester.pumpAndSettle();
          }

          final output = find.byType(TranslationOutput);
          final markdown = find.descendant(
            of: output,
            matching: find.byType(MarkstreamView),
          );
          Finder action(String label) => desktop
              ? find.byWidgetPredicate(
                  (widget) =>
                      widget is Semantics && widget.properties.tooltip == label,
                )
              : find.byTooltip(label);

          // Probe state only: counts and hit geometry, never request or source
          // content.
          final toastsAtStart = AppSnackBarManager().activeToasts.length;
          var consumedRequests = 0;

          /// Sends [source] with the given optional instruction and returns the
          /// open response, asserting what the request actually carried.
          Future<HttpResponse> start({
            required String source,
            required String expectedClause,
            String? instruction,
          }) async {
            HttpResponse? response;
            String? prompt;
            Object? requestedModel;
            expect(
              tester.widget<TranslationOutput>(output).streaming,
              isFalse,
              reason: 'The previous run must be finished before a new one.',
            );
            // Write the instruction first and the source last: the fake input
            // connection belongs to the field written last, and the source has
            // to be the one that reaches the request.
            await tester.showKeyboard(instructionField);
            await tester.enterText(instructionField, instruction ?? '');
            await tester.showKeyboard(sourceField);
            await tester.enterText(sourceField, source);
            await tester.pumpAndSettle();
            expect(
              tester
                  .widget<TextField>(sourceField)
                  .controller!
                  .text
                  .trim()
                  .isNotEmpty,
              isTrue,
              reason: 'The source field must hold the text before starting.',
            );
            final button = desktop
                ? find.text('Translate').last
                : find.widgetWithText(IosCardPress, 'Translate');
            // A button pushed outside the viewport swallows the tap without
            // failing, so its geometry is asserted before tapping.
            expect(
              tester.getBottomLeft(button).dy,
              lessThanOrEqualTo(
                tester.view.physicalSize.height /
                    tester.view.devicePixelRatio,
              ),
              reason: 'The translate button must be inside the viewport.',
            );
            if (!desktop) {
              expect(
                button.hitTestable(),
                findsOneWidget,
                reason: 'The translate button must be hit-testable.',
              );
            }
            Future<void> accept() async {
              if (!await requests.moveNext()) return;
              consumedRequests++;
              final request = requests.current;
              final body = jsonDecode(
                await utf8.decoder.bind(request).join(),
              ) as Map<String, dynamic>;
              requestedModel = body['model'];
              final messages = body['messages'] as List<dynamic>;
              prompt =
                  (messages.single as Map<String, dynamic>)['content']
                      as String;
              response = request.response
                ..headers.contentType = ContentType('text', 'event-stream')
                ..bufferOutput = false;
            }

            // The accept loop and the tap share one real-zone block: a pending
            // runAsync is a guarded call, so a tap outside it would conflict.
            await tester.runAsync(() async {
              unawaited(accept());
              await tester.tap(button);
            });
            await tester.pump();
            final newToasts =
                AppSnackBarManager().activeToasts.length - toastsAtStart;
            // Classification only: toast types and counts, never messages.
            final toastKinds = <String, int>{};
            for (final toast in AppSnackBarManager().activeToasts) {
              final kind = toast.notification.type.name;
              toastKinds.update(kind, (value) => value + 1, ifAbsent: () => 1);
            }
            final stopVisible = find.text('Stop').evaluate().isNotEmpty;
            expect(
              tester.widget<TranslationOutput>(output).streaming,
              isTrue,
              reason:
                  'Tapping Translate must start the request. '
                  '(requests=$consumedRequests, newToasts=$newToasts, '
                  'toastKinds=$toastKinds, stopVisible=$stopVisible)',
            );
            await _pumpUntil(tester, () => response != null);
            expect(
              requestedModel,
              desktop ? 'translation-model' : 'chat-fallback',
            );
            expect(assistants.currentAssistant!.chatModelId, 'gpt-image-2');
            expect(prompt, contains(expectedClause));
            expect(prompt, contains('<source_text>\n$source\n</source_text>'));
            expect(
              prompt,
              instruction == null || instruction.isEmpty
                  ? isNot(contains('<instruction>'))
                  : contains('<instruction>\n$instruction\n</instruction>'),
            );
            return response!;
          }

          Future<void> finish(HttpResponse response) async {
            await tester.runAsync(() async {
              response.write('data: [DONE]\n\n');
              await response.close();
            });
            await _pumpUntil(
              tester,
              () => !tester.widget<TranslationOutput>(output).streaming,
            );
          }

          // 1) Automatic target with an instruction: the model judges the
          // direction itself and the instruction outranks the rules.
          final autoResponse = await start(
            source: 'Translate this article.',
            expectedClause: 'Chinese body: English (en)',
            instruction: 'Keep it formal.',
          );
          const first = '\n\n  # Result\n\nTranslated **text** with \$x';
          const second = '^2\$.\n\n\$\$\n\\frac{a}{b}\n\$\$\n';
          const original = first + second;
          await tester.runAsync(() => _sendDelta(autoResponse, first));
          await _pumpUntil(tester, () => markdown.evaluate().isNotEmpty);
          expect(tester.widget<MarkstreamView>(markdown).streaming, isTrue);
          expect(find.byType(Math), findsNothing);
          expect(
            markdownParagraph(tester, 'Result').text.toPlainText(),
            'Result',
          );
          await tester.runAsync(() => _sendDelta(autoResponse, second));
          await _pumpUntil(
            tester,
            () => find.byType(Math).evaluate().length == 2,
          );
          await tester.tap(action('Copy result'));
          await tester.pump();
          expect(
            copied,
            original,
            reason: 'Copy must retain markup and whitespace.',
          );
          await finish(autoResponse);
          expect(find.byType(Math), findsNWidgets(2));
          await tester.tap(action('Copy result'));
          await tester.pump();
          expect(copied, original);

          // 2) An explicit target is named for the model, and a cleared
          // instruction leaves no block behind.
          await selectTarget(find.text('English'));
          expect(settings.translateTargetLang, 'en');
          final explicit = await start(
            source: 'Translate this article.',
            expectedClause: 'translate it into English (en),',
          );
          await finish(explicit);

          // 3) Clear All drops the source text, the result and the instruction.
          await tester.tap(action('Clear All'));
          await tester.pumpAndSettle();
          expect(markdown, findsNothing);
          expect(
            tester.widget<TextField>(instructionField).controller?.text,
            isEmpty,
          );

          // 4) A user-defined language keeps its own wording in the prompt.
          await selectTarget(find.text(custom.displayName));
          expect(settings.translateTargetLang, custom.code);
          final pending = await start(
            source: 'Another article with {target_lang}.',
            expectedClause: custom.displayName,
          );
          await tester.runAsync(() => _sendDelta(pending, first));
          await _pumpUntil(tester, () => markdown.evaluate().isNotEmpty);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Stop'));
          await _pumpUntil(
            tester,
            () => !tester.widget<MarkstreamView>(markdown).streaming,
          );
          expect(find.byType(Math), findsNothing);
          await tester.tap(action('Copy result'));
          await tester.pump();
          expect(
            copied,
            first,
            reason: 'A cancelled run keeps the text already streamed.',
          );
          expect(tester.takeException(), isNull);
          await tester.pump(const Duration(seconds: 4));
          await tester.pumpAndSettle();
          await tester.pumpWidget(const SizedBox.shrink());
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }
}
