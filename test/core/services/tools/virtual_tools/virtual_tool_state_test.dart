import 'package:flutter_test/flutter_test.dart';
import 'package:Kelivo/core/services/tools/virtual_tools/virtual_tool_state.dart';

Map<String, dynamic> _body(int index) => {
  'items': [
    {'index': index, 'title': 'T$index', 'content': 'body'},
  ],
};

void main() {
  test('one batch searches once, a later batch may search again', () {
    final state = VirtualToolRoundState();
    expect(state.beginSearch('b1'), isTrue);
    expect(state.searchedInBatch('b1'), isTrue);
    state.endSearch('b1', succeeded: true);
    expect(state.searchedInBatch('b1'), isFalse);
    expect(state.searches, 1);
    // A successful first batch never blocks a later batch of the round.
    expect(state.canSearch, isTrue);
    expect(state.beginSearch('b2'), isTrue);
    expect(state.beginSearch('b2'), isFalse);
  });

  test('an explicit round cap stops later batches', () {
    final state = VirtualToolRoundState(maxSearchesPerRound: 1);
    expect(state.beginSearch('b1'), isTrue);
    state.endSearch('b1', succeeded: true);
    expect(state.canSearch, isFalse);
    expect(state.beginSearch('b2'), isFalse);
  });

  test('a failure frees the round slot for a later batch only', () {
    final state = VirtualToolRoundState();
    expect(state.beginSearch('b1'), isTrue);
    state.endSearch('b1', succeeded: false);
    expect(state.canSearch, isTrue);
    expect(state.beginSearch('b1'), isFalse);
    expect(state.beginSearch('b2'), isTrue);
    expect(state.searches, 1);
  });

  test('a blank batch id is rejected', () {
    final state = VirtualToolRoundState();
    expect(state.beginSearch(''), isFalse);
    expect(state.beginSearch('   '), isFalse);
    expect(state.searches, 0);
  });

  test('batches never block each other while a slot is free', () {
    final state = VirtualToolRoundState(maxSearchesPerRound: 2);
    expect(state.beginSearch('b1'), isTrue);
    expect(state.beginSearch('b2'), isTrue);
    expect(state.beginSearch('b3'), isFalse);
    state.endSearch('b1', succeeded: true);
    state.endSearch('b2', succeeded: true);
    expect(state.canSearch, isFalse);
  });

  test('validated result bodies accumulate and reset clears everything', () {
    final state = VirtualToolRoundState();
    state.addResults([_body(1), _body(2)]);
    expect(state.results.length, 2);
    expect((state.results.first['items'] as List).length, 1);
    state.beginSearch('b1');
    state.endSearch('b1', succeeded: false);
    state.reset();
    expect(state.results, isEmpty);
    expect(state.searches, 0);
    expect(state.canSearch, isTrue);
    // A reset also forgets the searched batches.
    expect(state.beginSearch('b1'), isTrue);
  });

  test('the result list is unmodifiable from outside', () {
    final state = VirtualToolRoundState()..addResults([_body(1)]);
    expect(() => state.results.add(_body(2)), throwsUnsupportedError);
  });
}
