// Nova: the probe drops its tool cards by id from the event overlay, so the
// overlay itself has to forget exactly that event.

import 'package:Kelivo/features/home/controllers/streaming_tool_events.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _event(String id) => <String, dynamic>{
  'id': id,
  'name': 'search_web',
  'arguments': const <String, dynamic>{},
  'content': null,
};

List<Object?> _ids(StreamingToolEvents events) => [
  for (final event in events.snapshot) event['id'],
];

void main() {
  test('remove drops only the named event and refreshes the snapshot', () {
    final events = StreamingToolEvents()
      ..start(_event('a'))
      ..start(_event('b'));
    // Reading first caches a snapshot: a stale cache would keep showing 'a'.
    expect(_ids(events), ['a', 'b']);

    events.remove('a');

    expect(_ids(events), ['b']);
    expect(events.snapshot.single['name'], 'search_web');
  });

  test('remove ignores an unknown or blank id', () {
    final events = StreamingToolEvents([_event('a'), _event('b')]);

    events.remove('missing');
    events.remove('   ');

    expect(_ids(events), ['a', 'b']);
  });

  test('remove matches a whitespace-padded id', () {
    final events = StreamingToolEvents([_event('a'), _event('b')]);

    events.remove(' b ');

    expect(_ids(events), ['a']);
  });
}
