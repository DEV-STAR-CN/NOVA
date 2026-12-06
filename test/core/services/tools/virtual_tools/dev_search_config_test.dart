import 'package:flutter_test/flutter_test.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/dev_search_config.dart';

void main() {
  test('defaults: off, no network, no model', () {
    const config = DevSearchConfig.defaults;
    expect(config.enabled, isFalse);
    expect(config.networkSearchEnabled, isFalse);
    expect(config.preferredEngineId, isEmpty);
    expect(config.hasModel, isFalse);
    expect(config.validate(), 'missingModel');
  });

  test('the declaration is the native search tool', () {
    expect(DevSearchConfig.toolName, 'search_web');
    final function = DevSearchConfig.definition['function'] as Map;
    expect(function['name'], 'search_web');
    expect((function['parameters'] as Map)['properties'], contains('query'));
  });

  test('json round trip keeps every editable field', () {
    const config = DevSearchConfig(
      enabled: true,
      networkSearchEnabled: true,
      preferredEngineId: 'exa-1',
      modelProviderKey: 'provider-a',
      modelId: 'model-b',
      systemTemplate: 'system {{date}}',
      userTemplate: 'user {{query}}',
    );
    final restored = DevSearchConfig.fromJson(config.toJson());
    expect(restored, config);
    expect(restored.modelKey, 'provider-a::model-b');
    expect(restored.validate(), isNull);
  });

  test('missing or mistyped stored data falls back', () {
    final restored = DevSearchConfig.fromJson({
      'networkSearchEnabled': 'yes',
      'maxResults': 3,
      'enabled': null,
    });
    expect(restored, DevSearchConfig.defaults);
    expect(DevSearchConfig.fromJson(null), DevSearchConfig.defaults);
    expect(DevSearchConfig.fromJson('nope'), DevSearchConfig.defaults);
  });

  test('an empty model id counts as no model', () {
    const config = DevSearchConfig(modelProviderKey: 'p', modelId: '   ');
    expect(config.hasModel, isFalse);
    expect(config.modelKey, isNull);
    expect(config.validate(), 'missingModel');
  });

  test('copyWith can clear the selected model', () {
    const config = DevSearchConfig(modelProviderKey: 'p', modelId: 'm');
    final cleared = config.copyWith(clearModel: true);
    expect(cleared.hasModel, isFalse);
    expect(cleared.validate(), 'missingModel');
  });
}
