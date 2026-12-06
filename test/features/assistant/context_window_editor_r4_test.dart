import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:syncfusion_flutter_sliders/sliders.dart';

import 'package:Kelivo/core/providers/assistant_provider.dart';
import 'package:Kelivo/features/assistant/widgets/context_window_editor.dart';
import 'package:Kelivo/l10n/app_localizations.dart';

import '../../support/business_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('contextWindow non-linear scale mapping', () {
    test('all scale stops map to exact positions and round-trip cleanly', () {
      for (var i = 0; i < contextWindowScaleStops.length; i++) {
        final stop = contextWindowScaleStops[i];
        final pos = contextWindowValueToPosition(stop);
        expect(pos, closeTo(i.toDouble(), 1e-9));
        expect(contextWindowPositionToValue(pos), stop);
      }
    });

    test('out-of-range values and positions clamp to [1, 4096]', () {
      expect(contextWindowValueToPosition(-10), 0.0);
      expect(contextWindowValueToPosition(0), 0.0);
      expect(contextWindowValueToPosition(9999), 7.0);

      expect(contextWindowPositionToValue(-1.0), 1);
      expect(contextWindowPositionToValue(99.0), 4096);
    });

    test('intermediate values round-trip monotonically across segments', () {
      const samples = [2, 32, 63, 65, 96, 127, 192, 384, 768, 1536, 3072, 4095];
      var previousPos = -1.0;
      for (final value in samples) {
        final pos = contextWindowValueToPosition(value);
        expect(pos, greaterThan(previousPos));
        expect(contextWindowPositionToValue(pos), value);
        previousPos = pos;
      }
    });
  });

  group('contextWindow bound clamping', () {
    test('raising target above limit pushes limit up synchronously', () {
      final next = clampContextWindowWithTarget(300, 128);
      expect(next.target, 300);
      expect(next.limit, 300);
    });

    test('lowering limit below target pulls target down synchronously', () {
      final next = clampContextWindowWithLimit(300, 100);
      expect(next.target, 100);
      expect(next.limit, 100);
    });

    test('valid target <= limit preserves both bounds within [1, 4096]', () {
      final t = clampContextWindowWithTarget(0, 200);
      expect(t.target, 1);
      expect(t.limit, 200);

      final l = clampContextWindowWithLimit(50, 9999);
      expect(l.target, 50);
      expect(l.limit, 4096);
    });
  });

  group('ContextWindowEditor widget', () {
    late AssistantProvider assistants;
    late String assistantId;

    setUp(() async {
      assistants = AssistantProvider(
        preferences: createBusinessTestPreferences(),
      );
      await assistants.loaded;
      assistantId = await assistants.addAssistant(name: 'Editor');
      await assistants.updateAssistant(
        assistants.getById(assistantId)!.copyWith(
          limitContextMessages: true,
          contextMessageSize: 64,
          contextWindowTarget: 64,
          contextWindowLimit: 128,
        ),
      );
    });

    tearDown(() {
      assistants.dispose();
    });

    Future<void> pumpEditor(
      WidgetTester tester, {
      required Future<int?> Function(int initial, {String? title}) onExactInput,
    }) async {
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: assistants,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: ContextWindowEditor(
                    assistantId: assistantId,
                    onExactInput: onExactInput,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'renders SfSliders, scale labels, and dual clickable value pills with push/pull linkage',
      (tester) async {
        int? nextDialogReturn;
        final recordedInitials = <int>[];

        await pumpEditor(
          tester,
          onExactInput: (initial, {title}) async {
            recordedInitials.add(initial);
            return nextDialogReturn;
          },
        );

        expect(find.byType(SfSlider), findsNWidgets(2));
        for (final stop in contextWindowScaleStops) {
          expect(find.text('$stop'), findsWidgets);
        }
        expect(find.text('64–128 messages'), findsOneWidget);

        // Tap target pill (64) and enter 300 (> 128) -> pushes limit to 300.
        nextDialogReturn = 300;
        await tester.tap(find.byKey(const ValueKey('context_window_target_pill')));
        await tester.pumpAndSettle();

        expect(recordedInitials.last, 64);
        expect(find.text('300–300 messages'), findsOneWidget);
        var updated = assistants.getById(assistantId)!;
        expect(updated.contextWindowTarget, 300);
        expect(updated.contextWindowLimit, 300);
        expect(updated.contextMessageSize, 300);

        // Update limit to 512 via limit pill.
        nextDialogReturn = 512;
        await tester.tap(find.byKey(const ValueKey('context_window_limit_pill')));
        await tester.pumpAndSettle();
        expect(find.text('300–512 messages'), findsOneWidget);

        // Now tap limit pill (512) and enter 100 (< 300) -> pulls target to 100.
        nextDialogReturn = 100;
        await tester.tap(find.byKey(const ValueKey('context_window_limit_pill')));
        await tester.pumpAndSettle();

        expect(recordedInitials.last, 512);
        expect(find.text('100–100 messages'), findsOneWidget);
        updated = assistants.getById(assistantId)!;
        expect(updated.contextWindowTarget, 100);
        expect(updated.contextWindowLimit, 100);
        expect(updated.contextMessageSize, 100);
      },
    );
  });
}
