import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/models/auto_retry_options.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/api/multi_key_dispatch.dart';

ProviderConfig _cfg(String id) => ProviderConfig(
  id: id,
  enabled: true,
  name: id,
  apiKey: 'k',
  baseUrl: 'https://relay.test/v1',
  providerType: ProviderKind.openai,
);

/// Hands out one controllable stream per try and records what happened.
class _Tries {
  final sent = <String>[];
  final cancelled = <int>[];
  final controllers = <StreamController<String>>[];

  Stream<String> send(ProviderConfig cfg) {
    final index = sent.length;
    sent.add(cfg.id);
    final c = StreamController<String>(onCancel: () => cancelled.add(index));
    controllers.add(c);
    return c.stream;
  }
}

FirstOutputTimeout _timeout({int perTry = 30, int maxWait = 180}) =>
    FirstOutputTimeout(
      perTry: Duration(seconds: perTry),
      maxWait: Duration(seconds: maxWait),
    );

FirstOutputTimeout _shortTimeout() => FirstOutputTimeout(
  perTry: const Duration(milliseconds: 60),
  maxWait: const Duration(milliseconds: 150),
);

void main() {
  group('first-output timeout', () {
    test(
      'one key: three tries, the last one waits, then TIMEOUT',
      () => fakeAsync((async) {
        final tries = _Tries();
        Object? error;
        withKeyFallback<String>(
          [_cfg('a')],
          tries.send,
          timeout: _timeout(),
        ).listen((_) {}, onError: (Object e) => error = e);

        async.elapse(const Duration(seconds: 29));
        expect(tries.sent, ['a']);
        async.elapse(const Duration(seconds: 2));
        expect(tries.sent, ['a', 'a']);
        expect(tries.cancelled, [0]);
        async.elapse(const Duration(seconds: 30));
        expect(tries.sent, ['a', 'a', 'a']);
        // The third try is the last one: it is not dropped at 90 s.
        async.elapse(const Duration(seconds: 60));
        expect(tries.sent.length, 3);
        expect(error, isNull);
        async.elapse(const Duration(seconds: 60)); // 181 s
        expect(error, isA<RequestTimeoutException>());
        expect(error.toString(), 'TIMEOUT 请求超时');
        expect(tries.cancelled, [0, 1, 2]);
      }),
    );

    test(
      'two keys: three tries each, the second key answers late',
      () => fakeAsync((async) {
        final tries = _Tries();
        final got = <String>[];
        Object? error;
        withKeyFallback<String>(
          [_cfg('a'), _cfg('b')],
          tries.send,
          timeout: _timeout(),
        ).listen(got.add, onError: (Object e) => error = e);

        async.elapse(const Duration(seconds: 151));
        expect(tries.sent, ['a', 'a', 'a', 'b', 'b', 'b']);
        tries.controllers.last
          ..add('hello')
          ..close();
        async.flushMicrotasks();
        expect(got, ['hello']);
        expect(error, isNull);
      }),
    );

    // Cancelling a subscription resumes the request on a future outside
    // fakeAsync's control, so the tests that end or drop a try run in real
    // time with millisecond timeouts.
    test('output in time stops both clocks', () async {
      final tries = _Tries();
      final got = <String>[];
      Object? error;
      final done = Completer<void>();
      withKeyFallback<String>(
        [_cfg('a')],
        tries.send,
        timeout: _shortTimeout(),
      ).listen(
        got.add,
        onError: (Object e) => error = e,
        onDone: done.complete,
      );
      await pumpEventQueue();

      tries.controllers.single.add('first');
      // A long reply keeps going well past the longest wait.
      await Future<void>.delayed(const Duration(milliseconds: 250));
      tries.controllers.single
        ..add('more')
        ..close();
      await done.future;
      expect(tries.sent, ['a']);
      expect(got, ['first', 'more']);
      expect(error, isNull);
    });

    test(
      'status events do not count as the first output',
      () => fakeAsync((async) {
        final tries = _Tries();
        withKeyFallback<String>(
          [_cfg('a')],
          tries.send,
          isFirstOutput: (e) => e != 'status',
          timeout: _timeout(),
        ).listen((_) {}, onError: (_) {});
        async.flushMicrotasks();

        tries.controllers.single.add('status');
        async.elapse(const Duration(seconds: 31));
        expect(tries.sent, ['a', 'a']);
      }),
    );

    test(
      'the longest wait wins over the remaining tries',
      () => fakeAsync((async) {
        final tries = _Tries();
        Object? error;
        withKeyFallback<String>(
          [_cfg('a'), _cfg('b'), _cfg('c')],
          tries.send,
          timeout: _timeout(maxWait: 45),
        ).listen((_) {}, onError: (Object e) => error = e);

        async.elapse(const Duration(seconds: 46));
        expect(tries.sent, ['a', 'a']);
        expect(error, isA<RequestTimeoutException>());
      }),
    );

    test('a rejected key still moves on at once', () async {
      final tries = _Tries();
      withKeyFallback<String>(
        [_cfg('a'), _cfg('b')],
        tries.send,
        timeout: _timeout(),
      ).listen((_) {}, onError: (_) {});
      await pumpEventQueue();

      tries.controllers.single.addError(Exception('HTTP 401'));
      await pumpEventQueue();
      expect(tries.sent, ['a', 'b']);
    });

    test('stopping the request drops the try and sends no more', () async {
      final tries = _Tries();
      final timeout = _shortTimeout();
      final errors = <Object>[];
      final sub = timeout
          .bind(
            withKeyFallback<String>([_cfg('a')], tries.send, timeout: timeout),
          )
          .listen((_) {}, onError: errors.add);
      await pumpEventQueue();

      await sub.cancel();
      await pumpEventQueue();
      expect(tries.cancelled, [0]);
      // Past both the per-try timeout and the longest wait: nothing fires.
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(tries.sent, ['a']);
      expect(errors, isEmpty);
    });

    test('a finished request stops the clocks', () async {
      final timeout = _shortTimeout();
      await timeout
          .bind(
            withKeyFallback<String>(
              [_cfg('a')],
              (_) => Stream.value('hi'),
              timeout: timeout,
            ),
          )
          .toList();
      final tries = _Tries();
      // A disposed timeout starts no tries at all.
      await withKeyFallback<String>(
        [_cfg('a')],
        tries.send,
        timeout: timeout,
      ).toList();
      expect(tries.sent, isEmpty);
    });
  });

  group('AutoRetryOptions first-output fields', () {
    test('off by default, 30 s per try, 180 s at most', () {
      const d = AutoRetryOptions.defaults();
      expect(d.firstOutputTimeoutEnabled, isFalse);
      expect(d.firstOutputTimeoutSec, 30);
      expect(d.firstOutputMaxWaitSec, 180);
    });

    test('old saved settings load with the defaults', () {
      final o = AutoRetryOptions.fromJson({'enabled': true});
      expect(o.firstOutputTimeoutEnabled, isFalse);
      expect(o.firstOutputTimeoutSec, 30);
      expect(o.firstOutputMaxWaitSec, 180);
    });

    test('values survive a JSON round trip', () {
      final o = const AutoRetryOptions.defaults().copyWith(
        firstOutputTimeoutEnabled: true,
        firstOutputTimeoutSec: 20,
        firstOutputMaxWaitSec: 90,
      );
      final back = AutoRetryOptions.fromJson(o.toJson());
      expect(back.firstOutputTimeoutEnabled, isTrue);
      expect(back.firstOutputTimeoutSec, 20);
      expect(back.firstOutputMaxWaitSec, 90);
    });

    test('out-of-range values are clamped', () {
      final o = const AutoRetryOptions.defaults().copyWith(
        firstOutputTimeoutSec: 1,
        firstOutputMaxWaitSec: 999999,
      );
      expect(o.firstOutputTimeoutSec, 5);
      expect(o.firstOutputMaxWaitSec, 3600);
      // The longest wait is never shorter than one try.
      final p = const AutoRetryOptions.defaults().copyWith(
        firstOutputTimeoutSec: 60,
        firstOutputMaxWaitSec: 10,
      );
      expect(p.firstOutputMaxWaitSec, 60);
    });
  });
}
