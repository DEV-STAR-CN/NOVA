import 'package:flutter_test/flutter_test.dart';
import 'package:Kelivo/core/models/assistant.dart';
import 'package:Kelivo/core/models/conversation_context_window.dart';

void main() {
  group('ConversationContextWindow.fromExtras', () {
    Map<String, dynamic> stored(Object? start, Object? n, Object? m) => {
      ConversationContextWindow.key: {'start': start, 'n': n, 'm': m},
    };

    test('round-trips a valid window', () {
      final window = ConversationContextWindow.fromExtras(
        stored('group-a', 20, 60),
      );
      expect(window, isNotNull);
      expect(window!.startGroupId, 'group-a');
      expect(window.target, 20);
      expect(window.limit, 60);
    });

    test('missing key is no window', () {
      expect(ConversationContextWindow.fromExtras(const {}), isNull);
      expect(
        ConversationContextWindow.fromExtras(const {'prompt.system': 'x'}),
        isNull,
      );
    });

    test('non-map value is no window', () {
      expect(
        ConversationContextWindow.fromExtras(const {
          ConversationContextWindow.key: 'group-a',
        }),
        isNull,
      );
    });

    test('empty or non-string start is no window', () {
      expect(ConversationContextWindow.fromExtras(stored('', 20, 60)), isNull);
      expect(ConversationContextWindow.fromExtras(stored(42, 20, 60)), isNull);
      expect(ConversationContextWindow.fromExtras(stored(null, 20, 60)), isNull);
    });

    test('wrongly typed counts fall back instead of throwing', () {
      expect(
        ConversationContextWindow.fromExtras(stored('group-a', '20', 60)),
        isNull,
      );
      expect(
        ConversationContextWindow.fromExtras(stored('group-a', 20, true)),
        isNull,
      );
      expect(
        ConversationContextWindow.fromExtras(
          stored('group-a', double.infinity, 60),
        ),
        isNull,
      );
      expect(
        ConversationContextWindow.fromExtras(
          stored('group-a', double.nan, 60),
        ),
        isNull,
      );
    });

    test('out-of-range or inverted bounds are no window', () {
      expect(ConversationContextWindow.fromExtras(stored('g', 0, 60)), isNull);
      expect(ConversationContextWindow.fromExtras(stored('g', -5, 60)), isNull);
      expect(ConversationContextWindow.fromExtras(stored('g', 20, 4097)), isNull);
      // Inverted bounds are corrupt data, never a window.
      expect(ConversationContextWindow.fromExtras(stored('g', 70, 64)), isNull);
      // Equal bounds are the legacy fixed count: stored verbatim as [K,K] so the
      // editor can show it, and production resolves it to the fixed K path.
      final fixed = ConversationContextWindow.fromExtras(stored('g', 64, 64));
      expect(fixed, isNotNull);
      expect(fixed!.target, 64);
      expect(fixed.limit, 64);
      // Integral doubles stay usable.
      expect(
        ConversationContextWindow.fromExtras(stored('g', 20.0, 60.0))?.limit,
        60,
      );
    });

    test('applyTo replaces only its own key', () {
      const extras = {
        'prompt.system': 'keep me',
        'workspace.id': 'w1',
        ConversationContextWindow.key: 'garbage',
      };
      const window = ConversationContextWindow(
        startGroupId: 'group-b',
        target: 12,
        limit: 40,
      );
      final next = window.applyTo(extras);
      expect(next['prompt.system'], 'keep me');
      expect(next['workspace.id'], 'w1');
      expect(
        ConversationContextWindow.fromExtras(next)?.startGroupId,
        'group-b',
      );
      expect(next.length, extras.length);
    });

    test('clearFrom removes only its own key', () {
      const extras = {
        'prompt.system': 'keep me',
        ConversationContextWindow.key: {'start': 'g', 'n': 1, 'm': 2},
      };
      expect(
        ConversationContextWindow.clearFrom(extras).keys,
        unorderedEquals(['prompt.system']),
      );
      const withoutWindow = {'prompt.system': 'keep me'};
      expect(identical(ConversationContextWindow.clearFrom(withoutWindow), withoutWindow), isTrue);
    });

    test('remap keeps a surviving anchor and drops a vanished one', () {
      const window = ConversationContextWindow(
        startGroupId: 'old',
        target: 10,
        limit: 30,
      );
      final kept = window.remap(const {'old': 'new'});
      expect(kept?.startGroupId, 'new');
      expect(kept?.target, 10);
      expect(kept?.limit, 30);
      expect(window.remap(const {'other': 'new'}), isNull);

      final extras = window.applyTo(const {'prompt.system': 'x'});
      final forked = ConversationContextWindow.remapExtras(extras, const {'other': 'new'});
      expect(forked.containsKey(ConversationContextWindow.key), isFalse);
      expect(forked['prompt.system'], 'x');
    });
  });

  group('Assistant.contextWindowBounds', () {
    test('absent or wrongly typed values keep the legacy fixed count', () {
      expect(Assistant.contextWindowBounds(const {}), (null, null));
      expect(
        Assistant.contextWindowBounds(const {
          'contextWindowTarget': '20',
          'contextWindowLimit': 60,
        }),
        (null, null),
      );
      expect(
        Assistant.contextWindowBounds(const {
          'contextWindowTarget': 20,
          'contextWindowLimit': double.infinity,
        }),
        (null, null),
      );
    });

    test('equal bounds keep the fixed count, inverted ones fall back', () {
      // [K,K] survives the decoder so settings can show it; the rolling window
      // itself is resolved from target < limit only.
      expect(
        Assistant.contextWindowBounds(const {
          'contextWindowTarget': 64,
          'contextWindowLimit': 64,
        }),
        (64, 64),
      );
      expect(
        Assistant.contextWindowBounds(const {
          'contextWindowTarget': 90,
          'contextWindowLimit': 60,
        }),
        (null, null),
      );
      expect(
        Assistant.contextWindowBounds(const {
          'contextWindowTarget': 20,
          'contextWindowLimit': 60,
        }),
        (20, 60),
      );
    });

    test('out-of-range bounds are clamped before the ordering check', () {
      expect(
        Assistant.contextWindowBounds(const {
          'contextWindowTarget': 0,
          'contextWindowLimit': 5000,
        }),
        (Assistant.minContextMessageSize, Assistant.maxContextMessageSize),
      );
    });

    test('toJson/fromJson round-trips and a cleared window returns to legacy', () {
      const assistant = Assistant(
        id: 'a',
        name: 'A',
        limitContextMessages: true,
        contextMessageSize: 64,
        contextWindowTarget: 20,
        contextWindowLimit: 60,
      );
      final decoded = Assistant.fromJson(assistant.toJson());
      expect(decoded.contextWindowTarget, 20);
      expect(decoded.contextWindowLimit, 60);

      final cleared = decoded.copyWith(clearContextWindow: true);
      expect(cleared.contextWindowTarget, isNull);
      expect(cleared.contextWindowLimit, isNull);
      expect(cleared.contextMessageSize, 64);
    });
  });
}
