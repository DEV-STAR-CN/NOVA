// Nova: the tool policy of one generation.
//
// A policy answers three questions for a request, and every layer reads the
// same snapshot so they cannot disagree:
//   * declaration — which tools go into the request at all;
//   * final request — which tools survive in the encoded body, including the
//     ones a custom body / raw override put back;
//   * execution — which calls the handler will actually run.
//
// Two request kinds use it:
//   [ToolRequestKind.chat] is a normal chat turn. Turning page reading off
//   removes every real fetch path (client `fetch_url`, the built-in
//   @kelivo/fetch server, the browser tool, provider-hosted URL readers) and
//   nothing else: unrelated MCP servers, custom test tools and workspace tools
//   keep working.
//   [ToolRequestKind.devExecution] is the DEV search execution model. Without
//   web access it is called with no tools; with web access its final request
//   carries exactly one app-controlled real search and nothing else, no matter
//   what a raw body override asks for.
//
// The snapshot is captured once per generation. A settings change in the
// middle of a round therefore cannot leak into a request already in flight,
// and a DEV selection made for one round never reaches a normal round.

/// Which request a [ToolPolicySnapshot] governs.
enum ToolRequestKind {
  /// A normal chat turn: the user's assistant and provider settings apply.
  chat,

  /// The DEV search execution model, which must stay hermetic.
  devExecution,
}

/// The tools one generation may declare, carry on the wire, and execute.
class ToolPolicySnapshot {
  const ToolPolicySnapshot({
    this.kind = ToolRequestKind.chat,
    this.webFetchAllowed = true,
    this.searchBatchLimited = false,
    this.allowedToolNames,
    this.allowedDeclarationFingerprints,
    this.pinnedDeclarations,
    this.blockedFetchToolNames = const <String>{},
    this.hostedSearchAllowed = true,
  });

  /// A normal turn with page reading on: nothing is restricted.
  static const ToolPolicySnapshot chat = ToolPolicySnapshot();

  /// The DEV search execution model.
  ///
  /// [webAccess] on: the request may carry [searchToolName] only, in exactly
  /// the declaration the app advertises (see [allowedDeclarationFingerprints]).
  /// Off: no tools at all.
  static ToolPolicySnapshot devExecution({
    required bool webAccess,
    required String searchToolName,
    Map<String, String>? declarationFingerprints,
    Map<String, Map<String, dynamic>>? pinnedDeclarations,
  }) => ToolPolicySnapshot(
    kind: ToolRequestKind.devExecution,
    webFetchAllowed: false,
    // The DEV search tool owns its own one-per-batch gate
    // (VirtualToolRoundState); this flag is about the native search only.
    searchBatchLimited: false,
    allowedToolNames: webAccess ? {searchToolName} : const <String>{},
    allowedDeclarationFingerprints: webAccess ? declarationFingerprints : null,
    pinnedDeclarations: webAccess ? pinnedDeclarations : null,
    // The one controlled search replaces every provider-hosted search path.
    hostedSearchAllowed: false,
  );

  final ToolRequestKind kind;

  /// Whether a tool that actually reads a web page may be used.
  final bool webFetchAllowed;

  /// Whether one assistant response may run a single `search_web` call only.
  final bool searchBatchLimited;

  /// When non-null, the exact function names the request may carry. Anything
  /// else — MCP, workspace, memory, provider-hosted — is dropped.
  final Set<String>? allowedToolNames;

  /// Name → schema fingerprint of the declarations an allow-list admits.
  ///
  /// A provider or a raw override can define a function that reuses the
  /// allowed name with a different schema; only the app's own declaration (the
  /// one whose schema matches) is admitted.
  final Map<String, String>? allowedDeclarationFingerprints;

  /// Declarations that must reach the wire exactly once, keyed by function
  /// name, in the app's own OpenAI-shape form.
  ///
  /// A raw body override can drop the whole `tools` list or add a second entry
  /// of the same name. A pinned declaration is re-added when it is missing and
  /// duplicates of it are collapsed to the first one.
  final Map<String, Map<String, dynamic>>? pinnedDeclarations;

  /// Function names this generation knows are fetch capabilities.
  ///
  /// The declaration layer fills it from MCP routes (a user server may expose
  /// any name, so the route decides), which lets the final request drop exactly
  /// those names without guessing from a user's tool name.
  final Set<String> blockedFetchToolNames;

  /// Whether provider-hosted search declarations may stay on the wire. The DEV
  /// search replaces native search for its generation.
  final bool hostedSearchAllowed;

  bool get isDevExecution => kind == ToolRequestKind.devExecution;

  /// True when the policy restricts nothing, so callers can skip the work.
  bool get isUnrestricted =>
      !isDevExecution && webFetchAllowed && !searchBatchLimited;

  /// Whether a declared function name survives this policy. A hosted tool has
  /// no function name and is therefore never allowed by an allow-list.
  bool allowsName(String name) => allowedToolNames?.contains(name) ?? true;

  @override
  bool operator ==(Object other) =>
      other is ToolPolicySnapshot &&
      other.kind == kind &&
      other.webFetchAllowed == webFetchAllowed &&
      other.searchBatchLimited == searchBatchLimited &&
      _sameNames(other.allowedToolNames, allowedToolNames) &&
      _sameNames(
        other.allowedDeclarationFingerprints?.keys.toSet(),
        allowedDeclarationFingerprints?.keys.toSet(),
      ) &&
      _sameFingerprints(
        other.allowedDeclarationFingerprints,
        allowedDeclarationFingerprints,
      ) &&
      _samePinned(other.pinnedDeclarations, pinnedDeclarations) &&
      _sameNames(other.blockedFetchToolNames, blockedFetchToolNames) &&
      other.hostedSearchAllowed == hostedSearchAllowed;

  @override
  int get hashCode => Object.hash(
    kind,
    webFetchAllowed,
    searchBatchLimited,
    allowedToolNames == null
        ? null
        : Object.hashAllUnordered(allowedToolNames!),
    allowedDeclarationFingerprints == null
        ? null
        : Object.hashAllUnordered(
            allowedDeclarationFingerprints!.entries.map(
              (entry) => Object.hash(entry.key, entry.value),
            ),
          ),
    pinnedDeclarations == null
        ? null
        : Object.hashAllUnordered(pinnedDeclarations!.keys),
    blockedFetchToolNames.isEmpty
        ? null
        : Object.hashAllUnordered(blockedFetchToolNames),
    hostedSearchAllowed,
  );

  static bool _sameNames(Set<String>? a, Set<String>? b) {
    if (a == null || b == null) return a == b;
    return a.length == b.length && a.containsAll(b);
  }

  static bool _sameFingerprints(
    Map<String, String>? a,
    Map<String, String>? b,
  ) {
    if (a == null || b == null) return a == b;
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  static bool _samePinned(
    Map<String, Map<String, dynamic>>? a,
    Map<String, Map<String, dynamic>>? b,
  ) {
    if (a == null || b == null) return a == b;
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      final other = b[entry.key];
      if (other == null || !_sameDeclaration(entry.value, other)) return false;
    }
    return true;
  }

  static bool _sameDeclaration(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      final left = a[key];
      final right = b[key];
      if (left is Map && right is Map) {
        if (!_sameDeclaration(
          Map<String, dynamic>.from(left),
          Map<String, dynamic>.from(right),
        )) {
          return false;
        }
      } else if (left != right) {
        return false;
      }
    }
    return true;
  }
}
