// Nova: admission of the shared virtual tool across the batches of one round.
//
// A batch is one assistant response's tool calls. The search may run once per
// batch; a later batch is admitted again (an optional cap can stop the round).
// Every validated result body — the search `items` document and the prepared
// `result`/`status` document — is stored by value, so a later attempt or a
// later batch sees exactly what was returned.

/// Identity of one assistant response's tool calls, supplied by the dispatcher.
class VirtualToolBatchContext {
  const VirtualToolBatchContext(this.batchId);

  final String batchId;
}

/// Search admission and accumulated result bodies of one round.
class VirtualToolRoundState {
  VirtualToolRoundState({int maxSearchesPerRound = 0})
    : _maxSearches = maxSearchesPerRound < 0 ? 0 : maxSearchesPerRound;

  /// How many searches this round may run; 0 means no cap.
  int get maxSearchesPerRound => _maxSearches;

  final int _maxSearches;

  /// Batches that already searched this round, successful or not: one
  /// assistant response may never run a second real search.
  final Set<String> _searched = <String>{};
  final Set<String> _active = <String>{};
  final List<Map<String, dynamic>> _results = <Map<String, dynamic>>[];
  int _admits = 0;

  /// Validated result bodies of this round, in arrival order.
  List<Map<String, dynamic>> get results => List.unmodifiable(_results);

  /// Admitted searches that still hold their slot.
  int get searches => _admits;

  /// True while another search would be admitted. A round without a cap
  /// (`maxSearchesPerRound == 0`, the default) always admits the next batch,
  /// so a successful first batch never blocks a later batch.
  bool get canSearch => _maxSearches == 0 || _admits < _maxSearches;

  /// Reserves the search slot for [batchId].
  ///
  /// False when the batch already searched this round — even when its search
  /// failed and released the slot — or the round has no slot left.
  bool beginSearch(String batchId) {
    final id = batchId.trim();
    if (id.isEmpty || !canSearch || _searched.contains(id)) return false;
    _searched.add(id);
    _active.add(id);
    _admits++;
    return true;
  }

  /// Closes the search of [batchId]. A failure frees the slot so a later batch
  /// can search again; a success keeps it.
  void endSearch(String batchId, {required bool succeeded}) {
    if (!_active.remove(batchId.trim())) return;
    if (succeeded) return;
    if (_admits > 0) _admits--;
  }

  /// True while [batchId] holds an admitted search.
  bool searchedInBatch(String batchId) => _active.contains(batchId.trim());

  /// Appends validated result bodies only.
  void addResults(Iterable<Map<String, dynamic>> results) =>
      _results.addAll(results);

  /// Drops every slot and result, including the record of searched batches.
  void reset() {
    _searched.clear();
    _active.clear();
    _results.clear();
    _admits = 0;
  }
}
