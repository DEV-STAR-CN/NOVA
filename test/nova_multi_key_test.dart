import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:Kelivo/core/models/api_key_label.dart';
import 'package:Kelivo/core/models/api_keys.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/models/model_spec.dart';
import 'package:Kelivo/core/services/api/multi_key_dispatch.dart';
import 'package:Kelivo/core/services/api_key_manager.dart';
import 'package:Kelivo/core/services/multi_key_models.dart';
import 'package:Kelivo/features/home/widgets/chat_key_switcher.dart';

ApiKeyConfig _key(String id) =>
    ApiKeyConfig(id: id, key: 'sk-$id-secret', createdAt: 1, updatedAt: 1);

ProviderConfig _provider(
  String id,
  List<ApiKeyConfig> keys, {
  KeyManagementConfig km = const KeyManagementConfig(),
  List<String> models = const [],
}) => ProviderConfig(
  id: id,
  enabled: true,
  name: id,
  apiKey: '',
  baseUrl: 'https://example.test/v1',
  providerType: ProviderKind.openai,
  multiKeyEnabled: true,
  apiKeys: keys,
  keyManagement: km,
  models: models,
);

void main() {
  group('ApiKeyConfig Nova fields', () {
    test('old JSON without new fields still loads with safe defaults', () {
      final k = ApiKeyConfig.fromJson({'id': 'a', 'key': 'sk-1'});
      expect(k.multiplier, isNull);
      expect(k.requestFormat, isNull);
    });

    test('new fields survive a JSON round trip', () {
      final k = _key(
        'a',
      ).copyWith(multiplier: 1.5, requestFormat: KeyRequestFormat.anthropic);
      final back = ApiKeyConfig.fromJson(k.toJson());
      expect(back.multiplier, 1.5);
      expect(back.requestFormat, KeyRequestFormat.anthropic);
    });

    test('unknown requestFormat means follow the provider', () {
      final k = ApiKeyConfig.fromJson({
        'id': 'a',
        'key': 'x',
        'requestFormat': 'nope',
      });
      expect(k.requestFormat, isNull);
    });

    test('withLabel can clear alias and multiplier', () {
      final k = _key('a').copyWith(name: 'old', multiplier: 2);
      final cleared = k.withLabel(
        name: null,
        multiplier: null,
        key: k.key,
        priority: k.priority,
        requestFormat: k.requestFormat,
      );
      expect(cleared.name, isNull);
      expect(cleared.multiplier, isNull);
      expect(cleared.id, k.id);
    });
  });

  group('KeyManagementConfig Nova fields', () {
    test('old JSON without new fields still loads', () {
      final c = KeyManagementConfig.fromJson({'strategy': 'random'});
      expect(c.strategy, LoadBalanceStrategy.random);
      expect(c.selectedKeyId, isNull);
      expect(c.modelKeyTags, isNull);
    });

    test('model tags round trip and ignore malformed entries', () {
      final c = KeyManagementConfig.fromJson({
        'modelKeyTags': {
          'gpt-4o': ['a', 'b'],
          'broken': 'not-a-list',
        },
        'selectedKeyId': 'b',
      });
      expect(c.modelKeyTags, {
        'gpt-4o': ['a', 'b'],
      });
      expect(c.selectedKeyId, 'b');
      final back = KeyManagementConfig.fromJson(c.toJson());
      expect(back.modelKeyTags, c.modelKeyTags);
    });
  });

  group('ApiKeyLabel', () {
    test('alias length limit', () {
      expect(ApiKeyLabel.isValidName(null), isTrue);
      expect(ApiKeyLabel.isValidName('1234567890'), isTrue);
      expect(ApiKeyLabel.isValidName('12345678901'), isFalse);
    });

    test('multiplier parsing rejects out-of-range and junk', () {
      expect(ApiKeyLabel.parseMultiplier(''), isNull);
      expect(ApiKeyLabel.parseMultiplier('abc'), isNull);
      expect(ApiKeyLabel.parseMultiplier('-1'), isNull);
      expect(ApiKeyLabel.parseMultiplier('10.5'), isNull);
      expect(ApiKeyLabel.parseMultiplier('0'), 0);
      expect(ApiKeyLabel.parseMultiplier(' 1.5 '), 1.5);
    });

    test('multiplier display drops trailing zeros', () {
      expect(ApiKeyLabel.formatMultiplier(1.5), '1.5×');
      expect(ApiKeyLabel.formatMultiplier(2), '2×');
      expect(ApiKeyLabel.formatMultiplier(null), '');
    });

    test('masking never reveals short keys', () {
      expect(ApiKeyLabel.maskKey('short'), '****');
      expect(ApiKeyLabel.maskKey('sk-abcdefgh1234'), 'sk-a****1234');
      expect(ApiKeyLabel.displayName('  ', 'sk-abcdefgh1234'), 'sk-a****1234');
      expect(ApiKeyLabel.displayName('Main', 'sk-abcdefgh1234'), 'Main');
    });
  });

  group('candidateKeysForRequest', () {
    test('no grouping info keeps every available key', () {
      final p = _provider('cand-none', [_key('a'), _key('b')]);
      final ids = ApiKeyManager()
          .candidateKeysForRequest(p, 'm')
          .map((k) => k.id);
      expect(ids.toSet(), {'a', 'b'});
    });

    test('auto tags limit candidates to keys that see the model', () {
      final p = _provider(
        'cand-auto',
        [_key('a'), _key('b'), _key('c')],
        km: const KeyManagementConfig(
          strategy: LoadBalanceStrategy.priority,
          modelKeyTags: {
            'gpt-4o': ['b', 'c'],
          },
        ),
      );
      final ids = ApiKeyManager()
          .candidateKeysForRequest(p, 'gpt-4o')
          .map((k) => k.id);
      expect(ids.toSet(), {'b', 'c'});
    });

    test('manual tags override auto tags', () {
      final p = _provider(
        'cand-manual',
        [_key('a'), _key('b')],
        km: const KeyManagementConfig(
          modelKeyTags: {
            'm': ['a'],
          },
          modelKeyTagsManual: {
            'm': ['b'],
          },
        ),
      );
      final ids = ApiKeyManager()
          .candidateKeysForRequest(p, 'm')
          .map((k) => k.id);
      expect(ids, ['b']);
    });

    test('pinned key goes first, others stay as fallbacks', () {
      final p = _provider('cand-pinned', [
        _key('a'),
        _key('b'),
        _key('c'),
      ], km: const KeyManagementConfig(selectedKeyId: 'c'));
      final ids = ApiKeyManager()
          .candidateKeysForRequest(p, 'm')
          .map((k) => k.id)
          .toList();
      expect(ids.first, 'c');
      expect(ids.toSet(), {'a', 'b', 'c'});
    });

    test('disabled keys are never candidates', () {
      final p = _provider('cand-disabled', [
        _key('a').copyWith(status: ApiKeyStatus.disabled),
        _key('b'),
      ]);
      final ids = ApiKeyManager()
          .candidateKeysForRequest(p, 'm')
          .map((k) => k.id);
      expect(ids, ['b']);
    });

    test('pinned key that is disabled falls back to strategy', () {
      final p = _provider(
        'pin-disabled',
        [
          _key('a').copyWith(priority: 9),
          _key('b').copyWith(status: ApiKeyStatus.disabled),
          _key('c').copyWith(priority: 1),
        ],
        km: const KeyManagementConfig(
          strategy: LoadBalanceStrategy.priority,
          selectedKeyId: 'b',
        ),
      );
      final sel = ApiKeyManager().selectForProvider(p);
      expect(sel.key?.id, 'c');
      expect(sel.reason, 'strategy_priority');
      final ids = ApiKeyManager()
          .candidateKeysForRequest(p, 'm')
          .map((k) => k.id)
          .toList();
      expect(ids, ['c', 'a']);
    });

    test('round robin never skips ahead of a better priority', () {
      // The reported case: 0.3x keys at priority 9, 0.4x key at priority 5.
      final p = _provider('prio-rr', [
        _key('cheap1').copyWith(priority: 9),
        _key('dear').copyWith(priority: 5),
        _key('cheap2').copyWith(priority: 9),
      ]);
      final firsts = <String>{};
      for (var i = 0; i < 4; i++) {
        final ids = ApiKeyManager()
            .candidateKeysForRequest(p, 'm')
            .map((k) => k.id)
            .toList();
        expect(ids.first, 'dear');
        expect(ids.skip(1).toSet(), {'cheap1', 'cheap2'});
        firsts.add(ids[1]);
      }
      // Keys sharing a priority still take turns as fallbacks.
      expect(firsts, {'cheap1', 'cheap2'});
      expect(ApiKeyManager().selectForProvider(p).key?.id, 'dear');
    });

    test('keys sharing the best priority take turns', () {
      final p = _provider('prio-rr-top', [
        _key('a').copyWith(priority: 1),
        _key('b').copyWith(priority: 1),
        _key('c').copyWith(priority: 2),
      ]);
      final firsts = [
        for (var i = 0; i < 4; i++)
          ApiKeyManager().candidateKeysForRequest(p, 'm').first.id,
      ];
      expect(firsts.toSet(), {'a', 'b'});
      expect(ApiKeyManager().candidateKeysForRequest(p, 'm').last.id, 'c');
    });

    test('random keeps priority order between groups', () {
      final p = _provider('prio-random', [
        _key('low').copyWith(priority: 8),
        _key('high').copyWith(priority: 2),
      ], km: const KeyManagementConfig(strategy: LoadBalanceStrategy.random));
      for (var i = 0; i < 5; i++) {
        expect(
          ApiKeyManager()
              .candidateKeysForRequest(p, 'm')
              .map((k) => k.id)
              .toList(),
          ['high', 'low'],
        );
      }
    });

    test('model nobody is tagged for still gets every key, pin first', () {
      final p = _provider(
        'untagged-model',
        [_key('a'), _key('b')],
        km: const KeyManagementConfig(
          selectedKeyId: 'b',
          modelKeyTags: {
            'other': ['a'],
          },
        ),
      );
      final ids = ApiKeyManager()
          .candidateKeysForRequest(p, 'manual-model')
          .map((k) => k.id)
          .toList();
      expect(ids.first, 'b');
      expect(ids.toSet(), {'a', 'b'});
    });
  });

  group('testModelForKey', () {
    test('prefers a configured model the key can actually see', () {
      final p = _provider(
        'test-model',
        [_key('a')],
        km: const KeyManagementConfig(
          modelKeyTags: {
            'gpt-3.5': ['a'],
          },
        ),
        models: const ['gpt-4o', 'gpt-3.5'],
      );
      expect(ModelKeyGrouping.testModelForKey(p, 'a', 'gpt-4o'), 'gpt-3.5');
      expect(ModelKeyGrouping.testModelForKey(p, 'zzz', 'gpt-4o'), 'gpt-4o');
    });
  });
  group('withSelectedKeyId', () {
    test('sets and clears the pinned key, keeping other fields', () {
      const base = KeyManagementConfig(
        strategy: LoadBalanceStrategy.random,
        modelKeyTags: {
          'm': ['a'],
        },
      );
      final pinned = base.withSelectedKeyId('a');
      expect(pinned.selectedKeyId, 'a');
      expect(pinned.strategy, LoadBalanceStrategy.random);
      expect(pinned.modelKeyTags, base.modelKeyTags);
      expect(pinned.withSelectedKeyId(null).selectedKeyId, isNull);
    });
  });

  group('configForKey', () {
    ProviderConfig cfg(ProviderKind kind, String base) => ProviderConfig(
      id: 'relay',
      enabled: true,
      name: 'relay',
      apiKey: 'provider-key',
      baseUrl: base,
      providerType: kind,
      multiKeyEnabled: true,
      apiKeys: [_key('a')],
    );

    test('key without a format keeps the provider protocol and URL', () {
      final c = configForKey(
        cfg(ProviderKind.claude, 'https://relay.test/v1'),
        _key('a'),
      );
      expect(c.providerType, ProviderKind.claude);
      expect(c.baseUrl, 'https://relay.test/v1');
      expect(c.apiKey, 'sk-a-secret');
      expect(c.multiKeyEnabled, isFalse);
    });

    test('anthropic key on an openai relay switches protocol, same /v1', () {
      final c = configForKey(
        cfg(ProviderKind.openai, 'https://relay.test/v1'),
        _key('a').copyWith(requestFormat: KeyRequestFormat.anthropic),
      );
      expect(c.providerType, ProviderKind.claude);
      expect(c.baseUrl, 'https://relay.test/v1');
    });

    test('gemini key moves /v1 to /v1beta and back', () {
      final g = configForKey(
        cfg(ProviderKind.openai, 'https://relay.test/v1/'),
        _key('a').copyWith(requestFormat: KeyRequestFormat.gemini),
      );
      expect(g.providerType, ProviderKind.google);
      expect(g.baseUrl, 'https://relay.test/v1beta');
      final o = configForKey(
        cfg(ProviderKind.google, 'https://relay.test/v1beta'),
        _key('a').copyWith(requestFormat: KeyRequestFormat.openai),
      );
      expect(o.baseUrl, 'https://relay.test/v1');
    });

    test('unusual base URLs are left alone', () {
      final c = configForKey(
        cfg(ProviderKind.openai, 'https://relay.test/api'),
        _key('a').copyWith(requestFormat: KeyRequestFormat.gemini),
      );
      expect(c.baseUrl, 'https://relay.test/api');
    });
  });

  group('keyedConfigsForRequest', () {
    test('single-key providers are passed through unchanged', () {
      final p = _provider('pass-through', []).copyWith(multiKeyEnabled: false);
      expect(keyedConfigsForRequest(p, 'm'), [same(p)]);
    });

    test('multi-key providers get one config per candidate key', () {
      final p = _provider('keyed', [_key('a'), _key('b')]);
      final keys = keyedConfigsForRequest(p, 'm').map((c) => c.apiKey);
      expect(keys.toSet(), {'sk-a-secret', 'sk-b-secret'});
    });
  });

  group('isKeyRejectedError', () {
    test('auth, quota and rate-limit failures move to the next key', () {
      expect(isKeyRejectedError(Exception('HTTP 401: Unauthorized')), isTrue);
      expect(isKeyRejectedError(Exception('HTTP 429 too many')), isTrue);
      expect(isKeyRejectedError(Exception('当前分组无可用渠道')), isTrue);
    });

    test('other failures do not', () {
      expect(isKeyRejectedError(Exception('HTTP 500 boom')), isFalse);
      expect(isKeyRejectedError(Exception('HTTP 400 bad request')), isFalse);
    });
  });

  group('withKeyFallback', () {
    final configs = [
      _provider('fb-1', []).copyWith(apiKey: 'first'),
      _provider('fb-2', []).copyWith(apiKey: 'second'),
    ];

    test('rejected key before output falls through to the next key', () async {
      final tried = <String>[];
      final out = await withKeyFallback<String>(configs, (c) async* {
        tried.add(c.apiKey);
        if (c.apiKey == 'first') throw Exception('HTTP 401');
        yield 'ok';
      }).toList();
      expect(tried, ['first', 'second']);
      expect(out, ['ok']);
    });

    test('error after output is not retried with another key', () async {
      final tried = <String>[];
      final stream = withKeyFallback<String>(configs, (c) async* {
        tried.add(c.apiKey);
        yield 'partial';
        throw Exception('HTTP 401');
      });
      await expectLater(stream.toList(), throwsException);
      expect(tried, ['first']);
    });

    test('status events do not count as output', () async {
      final tried = <String>[];
      final out = await withKeyFallback<String>(configs, (c) async* {
        tried.add(c.apiKey);
        yield 'retrying';
        if (c.apiKey == 'first') throw Exception('HTTP 429');
        yield 'ok';
      }, isOutput: (e) => e != 'retrying').toList();
      expect(tried, ['first', 'second']);
      expect(out, ['retrying', 'retrying', 'ok']);
    });

    test('non-key errors are thrown immediately', () async {
      final tried = <String>[];
      final stream = withKeyFallback<String>(configs, (c) async* {
        tried.add(c.apiKey);
        throw Exception('HTTP 500');
      });
      await expectLater(stream.toList(), throwsException);
      expect(tried, ['first']);
    });

    test('last key error is surfaced', () async {
      final stream = withKeyFallback<String>(
        configs,
        (c) => Stream<String>.error(Exception('HTTP 401 ${c.apiKey}')),
      );
      await expectLater(
        stream.toList(),
        throwsA(predicate((e) => e.toString().contains('second'))),
      );
    });

    test('a hand-picked key falls back on any error before output', () async {
      final tried = <String>[];
      final out = await withKeyFallback<String>(configs, (c) async* {
        tried.add(c.apiKey);
        if (c.apiKey == 'first') throw Exception('HTTP 500 upstream down');
        yield 'ok';
      }, firstIsPinned: true).toList();
      expect(tried, ['first', 'second']);
      expect(out, ['ok']);
    });

    test('only the hand-picked key gets the broad fallback', () async {
      final three = [...configs, configs.first.copyWith(apiKey: 'third')];
      final tried = <String>[];
      final stream = withKeyFallback<String>(three, (c) async* {
        tried.add(c.apiKey);
        throw Exception('HTTP 500');
      }, firstIsPinned: true);
      await expectLater(stream.toList(), throwsException);
      expect(tried, ['first', 'second']);
    });

    test('user cancel never falls back', () async {
      final tried = <String>[];
      final stream = withKeyFallback<String>(configs, (c) async* {
        tried.add(c.apiKey);
        throw http.ClientException('cancelled');
      }, firstIsPinned: true);
      await expectLater(stream.toList(), throwsA(isA<http.ClientException>()));
      expect(tried, ['first']);
    });
  });

  group('planKeyedRequest', () {
    test('marks the first config as pinned only when it is the pick', () {
      final pinned = _provider('plan-pinned', [
        _key('a'),
        _key('b'),
      ], km: const KeyManagementConfig(selectedKeyId: 'b'));
      final plan = planKeyedRequest(pinned, 'm');
      expect(plan.firstIsPinned, isTrue);
      expect(plan.configs.first.apiKey, 'sk-b-secret');

      final auto = _provider('plan-auto', [_key('a'), _key('b')]);
      expect(planKeyedRequest(auto, 'm').firstIsPinned, isFalse);
    });
  });

  group('chat key switcher', () {
    test('lists only keys that serve the model', () {
      final p = _provider(
        'switch-model',
        [_key('a'), _key('b'), _key('c')],
        km: const KeyManagementConfig(
          modelKeyTags: {
            'gpt-4o': ['a', 'c'],
          },
        ),
      );
      expect(switchableKeys(p, 'gpt-4o').map((k) => k.id), ['a', 'c']);
      expect(switchableKeys(p, 'unknown').map((k) => k.id), ['a', 'b', 'c']);
    });

    test('hidden for single-key or one-key providers', () {
      expect(showsKeySwitcher(null, 'm'), isFalse);
      expect(showsKeySwitcher(_provider('one', [_key('a')]), 'm'), isFalse);
      final off = _provider('off', [
        _key('a'),
        _key('b'),
      ]).copyWith(multiKeyEnabled: false);
      expect(showsKeySwitcher(off, 'm'), isFalse);
      expect(
        showsKeySwitcher(_provider('two', [_key('a'), _key('b')]), 'm'),
        isTrue,
      );
    });

    test('a pick that cannot serve the model reads as automatic', () {
      final p = _provider(
        'switch-pin',
        [_key('a'), _key('b')],
        km: const KeyManagementConfig(
          selectedKeyId: 'b',
          modelKeyTags: {
            'gpt-4o': ['a'],
          },
        ),
      );
      expect(pinnedSwitchableKey(p, 'gpt-4o'), isNull);
      expect(pinnedSwitchableKey(p, 'other')?.id, 'b');
    });
  });

  group('fetchModelsPerKey', () {
    ModelSpec m(String id) => ModelSpec(id: id, displayName: id);

    test('merges models and records which key sees which', () async {
      final p = _provider('fetch', [_key('a'), _key('b')]);
      final r = await fetchModelsPerKey(
        p,
        lister: (c) async => c.apiKey == 'sk-a-secret'
            ? [m('gpt-4o'), m('shared')]
            : [m('shared'), m('cheap')],
      );
      expect(r.models.map((x) => x.id), ['gpt-4o', 'shared', 'cheap']);
      expect(r.tags, {
        'gpt-4o': ['a'],
        'shared': ['a', 'b'],
        'cheap': ['b'],
      });
      expect(r.failedKeyIds, isEmpty);
    });

    test('one failing key does not hide the others', () async {
      final p = _provider('fetch-partial', [_key('a'), _key('b')]);
      final r = await fetchModelsPerKey(
        p,
        lister: (c) async {
          if (c.apiKey == 'sk-a-secret') throw Exception('HTTP 401');
          return [m('x')];
        },
      );
      expect(r.models.map((x) => x.id), ['x']);
      expect(r.failedKeyIds, {'a'});
    });

    test('all keys failing throws', () async {
      final p = _provider('fetch-fail', [_key('a')]);
      await expectLater(
        fetchModelsPerKey(p, lister: (_) async => throw Exception('x')),
        throwsException,
      );
    });

    test('failed keys keep their previous tags on merge', () {
      const fetched = PerKeyModels(
        [],
        {
          'new': ['b'],
        },
        {'a'},
      );
      final merged = mergeKeyTags({
        'old': ['a', 'b'],
      }, fetched);
      expect(merged, {
        'new': ['b'],
        'old': ['a'],
      });
    });
  });
}
