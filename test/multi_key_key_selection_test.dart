import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/models/api_keys.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/api_key_manager.dart';

const _now = 1000000;
const _cooldownMs = 5 * 60 * 1000;

ApiKeyConfig _key(
  String id, {
  bool isEnabled = true,
  ApiKeyStatus status = ApiKeyStatus.active,
  int updatedAt = _now,
  int priority = 5,
}) => ApiKeyConfig(
  id: id,
  key: 'sk-$id',
  isEnabled: isEnabled,
  priority: priority,
  status: status,
  createdAt: 1,
  updatedAt: updatedAt,
);

ProviderConfig _provider(
  List<ApiKeyConfig> keys, {
  String? pinnedId,
  LoadBalanceStrategy strategy = LoadBalanceStrategy.roundRobin,
}) => ProviderConfig.defaultsFor('relay', displayName: 'Relay').copyWith(
  multiKeyEnabled: true,
  apiKeys: keys,
  models: const ['test-model'],
  keyManagement: KeyManagementConfig(
    strategy: strategy,
    selectedKeyId: pinnedId,
  ),
);

List<String> _usable(List<ApiKeyConfig> keys) => [
  for (final key in ApiKeyManager.availableKeys(_provider(keys), now: _now))
    key.id,
];

void main() {
  group('isKeyUsable', () {
    ApiKeyConfig key({
      bool isEnabled = true,
      ApiKeyStatus status = ApiKeyStatus.active,
      int updatedAt = _now,
    }) => _key('a', isEnabled: isEnabled, status: status, updatedAt: updatedAt);

    bool usable(ApiKeyConfig k) =>
        ApiKeyManager.isKeyUsable(k, now: _now, cooldownMs: _cooldownMs);

    test('an active, enabled key is usable', () {
      expect(usable(key()), isTrue);
    });

    test('the user switch wins over the status', () {
      expect(usable(key(isEnabled: false)), isFalse);
      expect(usable(key(status: ApiKeyStatus.disabled)), isFalse);
      expect(
        usable(key(status: ApiKeyStatus.disabled, updatedAt: _now - 9 * 60000)),
        isFalse,
        reason: 'explicit disable never times out',
      );
    });

    test('failure markers keep a key out', () {
      expect(usable(key(status: ApiKeyStatus.error)), isFalse);
      expect(
        usable(key(status: ApiKeyStatus.error, updatedAt: _now - 9 * 60000)),
        isFalse,
      );
      expect(usable(key(status: ApiKeyStatus.rateLimited)), isFalse);
    });
  });

  group('availableKeys', () {
    test('keeps saved order and drops unusable keys', () {
      final keys = [
        _key('a'),
        _key('b', isEnabled: false),
        _key('c', status: ApiKeyStatus.disabled),
        _key('d', status: ApiKeyStatus.error),
        _key('e'),
      ];

      expect(_usable(keys), ['a', 'e']);
    });
  });

  group('preferredStableKey', () {
    test('the pinned key wins while it is usable', () {
      final provider = _provider([
        _key('a'),
        _key('b'),
        _key('c'),
      ], pinnedId: 'c');

      expect(ApiKeyManager.preferredStableKey(provider)?.id, 'c');
    });

    test('an unusable pin falls back to the highest priority key', () {
      final provider = _provider([
        _key('a', priority: 7),
        _key('b', priority: 2),
        _key('pinned', priority: 9, isEnabled: false),
      ], pinnedId: 'pinned');

      expect(ApiKeyManager.preferredStableKey(provider)?.id, 'b');
    });

    test('a tie keeps the first saved key', () {
      final provider = _provider([
        _key('first', priority: 3),
        _key('second', priority: 3),
      ]);

      expect(ApiKeyManager.preferredStableKey(provider)?.id, 'first');
    });

    test('returns null when nothing is usable', () {
      final provider = _provider([
        _key('a', isEnabled: false),
        _key('b', status: ApiKeyStatus.disabled),
      ]);

      expect(ApiKeyManager.preferredStableKey(provider), isNull);
    });

    test('does not advance the rotation cursor', () {
      final provider = _provider([
        _key('a'),
        _key('b'),
        _key('c'),
      ], strategy: LoadBalanceStrategy.roundRobin);

      final first = ApiKeyManager().candidateKeysForRequest(
        provider,
        'test-model',
      );
      final stable = ApiKeyManager.preferredStableKey(provider);
      final second = ApiKeyManager().candidateKeysForRequest(
        provider,
        'test-model',
      );

      // Reading the balance key must not consume a rotation turn.
      expect(stable?.id, 'a');
      expect(first.first.id, 'a');
      expect(second.first.id, 'b');
    });
  });
}
