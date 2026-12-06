import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/models/image_param_definition.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/image_gen/image_gen_params.dart';
import 'package:Kelivo/features/image_gen/widgets/image_params_panel.dart';
import 'package:Kelivo/icons/lucide_adapter.dart';
import 'package:Kelivo/l10n/app_localizations.dart';

ProviderConfig _relay(String base) => ProviderConfig(
  id: 'Relay',
  enabled: true,
  name: 'Relay',
  apiKey: 'test-key',
  baseUrl: base,
  providerType: ProviderKind.openai,
);

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('zh'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  group('panel', () {
    testWidgets('picking, un-picking and resetting values', (tester) async {
      final cfg = _relay('https://relay.test/v1');
      var draft = const ImageParamsDraft();
      await tester.pumpWidget(
        _app(
          ImageParamsPanel(
            modelLabel: 'gpt-image-2',
            specs: ImageGenParams.controlSpecsFor(cfg, 'gpt-image-2'),
            values: const {},
            customParams: const [],
            presets: const [],
            bodyRows: const [],
            reservedCustomKeys: ImageGenParams.reservedCustomKeys,
            onDraftChanged: (value) async => draft = value,
            onBodyChanged: (_) async {},
          ),
        ),
      );
      expect(find.text('比例'), findsOneWidget);
      expect(find.text('质量'), findsOneWidget);

      await tester.tap(find.text('16:9'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('高'));
      await tester.pumpAndSettle();
      expect(draft.values, {'aspect_ratio': '16:9', 'quality': 'high'});

      // "Default" under Aspect ratio is the first of the default chips.
      await tester.tap(find.text('默认').first);
      await tester.pumpAndSettle();
      expect(draft.values, {'quality': 'high'});

      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(draft.values, isEmpty);
      expect(find.text('重置'), findsNothing);
    });

    testWidgets('unknown models only offer custom parameters', (tester) async {
      final cfg = _relay('https://relay.test/v1');
      await tester.pumpWidget(
        _app(
          ImageParamsPanel(
            modelLabel: 'nai-diffusion-5',
            specs: ImageGenParams.controlSpecsFor(cfg, 'nai-diffusion-5'),
            values: const {},
            customParams: const [],
            presets: const [],
            bodyRows: const [],
            reservedCustomKeys: ImageGenParams.reservedCustomKeys,
            onDraftChanged: (_) async {},
            onBodyChanged: (_) async {},
          ),
        ),
      );
      expect(find.textContaining('暂时不了解'), findsOneWidget);
      expect(find.text('比例'), findsNothing);
      expect(find.text('自定义参数'), findsOneWidget);
    });

    testWidgets('custom parameter rows report empty, repeated and reserved '
        'names', (tester) async {
      await tester.pumpWidget(
        _app(
          ImageParamsPanel(
            modelLabel: 'nai-diffusion-5',
            specs: const {},
            values: const {},
            customParams: const [
              ImageCustomParam(key: '', value: 'x'),
              ImageCustomParam(key: 'seed', value: 1),
              ImageCustomParam(key: 'seed', value: 2),
              ImageCustomParam(key: 'size', value: '1024x1024'),
            ],
            presets: const [],
            bodyRows: const [],
            reservedCustomKeys: ImageGenParams.reservedCustomKeys,
            onDraftChanged: (_) async {},
            onBodyChanged: (_) async {},
          ),
        ),
      );
      expect(find.text('请填写字段名'), findsOneWidget);
      expect(find.text('字段名重复'), findsOneWidget);
      expect(find.text('该字段名由 Nova 控制，不能自定义'), findsOneWidget);
    });

    testWidgets('presets are listed, selected, edited and added', (
      tester,
    ) async {
      var draft = const ImageParamsDraft();
      await tester.pumpWidget(
        _app(
          ImageParamsPanel(
            modelLabel: 'nai-diffusion-5',
            specs: const {},
            values: const {},
            customParams: const [],
            presets: const ['2k'],
            bodyRows: const [],
            reservedCustomKeys: ImageGenParams.reservedCustomKeys,
            onDraftChanged: (value) async => draft = value,
            onBodyChanged: (_) async {},
          ),
        ),
      );
      expect(find.text('分辨率预设'), findsOneWidget);
      expect(find.text('2k'), findsOneWidget);

      await tester.tap(find.text('2k'));
      await tester.pumpAndSettle();
      expect(draft.values, {'resolution': '2k'});
      expect(draft.presets, ['2k']);

      // Editing keeps the selection: the renamed value replaces the old one.
      await tester.tap(find.byIcon(Lucide.SquarePen));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '4k');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(draft.presets, ['4k']);
      expect(draft.values, {'resolution': '4k'});
      expect(find.text('4k'), findsOneWidget);
    });
  });

  test('summary shows ratio, resolution, quality and count', () async {
    final l10n = await AppLocalizations.delegate.load(const Locale('zh'));
    expect(
      imageParamsSummary({
        'aspect_ratio': '16:9',
        'resolution': '2K',
        'quality': 'high',
        'n': 3,
        'background': 'opaque',
      }, l10n),
      '16:9 · 2K · 高 · ×3',
    );
    expect(imageParamsSummary(const {}, l10n), isNull);
  });
}
