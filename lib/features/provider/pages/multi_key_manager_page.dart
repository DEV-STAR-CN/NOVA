import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../core/models/api_keys.dart';
import '../../../core/models/api_key_label.dart';
import '../../../core/services/multi_key_probe.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../model/widgets/model_select_sheet.dart';
import '../../../shared/widgets/ios_switch.dart';
import '../../../shared/widgets/ios_tile_button.dart';
import '../../../core/services/haptics.dart';
import 'package:Kelivo/theme/app_font_weights.dart';
import 'package:Kelivo/theme/app_semantic_colors.dart';
import 'package:Kelivo/shared/widgets/section_card.dart';

class MultiKeyManagerPage extends StatefulWidget {
  const MultiKeyManagerPage({
    super.key,
    required this.providerKey,
    required this.providerDisplayName,
  });
  final String providerKey;
  final String providerDisplayName;

  @override
  State<MultiKeyManagerPage> createState() => _MultiKeyManagerPageState();
}

class _MultiKeyManagerPageState extends State<MultiKeyManagerPage> {
  String? _detectModelId;
  bool _detecting = false;
  String? _testingKeyId;
  // Tail of the queued automatic probes, so they run one after another.
  Future<void>? _autoProbeTail;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final settings = context.watch<SettingsProvider>();
    final cfg = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final apiKeys = List<ApiKeyConfig>.from(
      cfg.apiKeys ?? const <ApiKeyConfig>[],
    );
    final total = apiKeys.length;
    final normal = apiKeys.where((k) => k.status == ApiKeyStatus.active).length;
    final errors = apiKeys.where((k) => k.status == ApiKeyStatus.error).length;
    // accuracy metric removed from UI; no longer needed

    return Scaffold(
      appBar: AppBar(
        leading: Tooltip(
          message: l10n.settingsPageBackButton,
          child: _TactileIconButton(
            icon: Lucide.ArrowLeft,
            color: cs.onSurface,
            semanticLabel: l10n.settingsPageBackButton,
            onTap: () => Navigator.of(context).maybePop(),
          ),
        ),
        title: Text(l10n.multiKeyPageTitle),
        actions: [
          Tooltip(
            message: l10n.multiKeyPageDeleteErrorsTooltip,
            child: _TactileIconButton(
              icon: Lucide.Trash2,
              color: cs.onSurface,
              semanticLabel: l10n.multiKeyPageDeleteErrorsTooltip,
              onTap: _onDeleteAllErrorKeys,
            ),
          ),
          if (_detecting)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: cs.primary,
                ),
              ),
            )
          else
            Tooltip(
              message: l10n.multiKeyPageDetect,
              child: _TactileIconButton(
                icon: Lucide.HeartPulse,
                color: cs.onSurface,
                semanticLabel: l10n.multiKeyPageDetect,
                onTap: _onDetect,
                onLongPress: _onPickDetectModel,
              ),
            ),
          Tooltip(
            message: l10n.multiKeyPageAdd,
            child: _TactileIconButton(
              icon: Lucide.Plus,
              color: cs.onSurface,
              semanticLabel: l10n.multiKeyPageAdd,
              onTap: _onAddKeys,
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          SectionCard(
            children: [
              _iosRow(
                context,
                label: l10n.multiKeyPageTotal,
                trailing: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Text(
                    '$total',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: AppFontWeights.medium,
                    ),
                  ),
                ),
              ),
              _iosRow(
                context,
                label: l10n.multiKeyPageNormal,
                trailing: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Text(
                    '$normal',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: AppFontWeights.medium,
                    ),
                  ),
                ),
              ),
              _iosRow(
                context,
                label: l10n.multiKeyPageError,
                trailing: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Text(
                    '$errors',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: AppFontWeights.medium,
                    ),
                  ),
                ),
              ),
              _strategyRow(context, cfg),
              _pinnedKeyRow(context, cfg, apiKeys),
              _iosRow(
                context,
                label: l10n.multiKeyPageAutoDetect,
                trailing: Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: IosSwitch(
                    value: cfg.keyManagement?.autoDetectEnabled ?? false,
                    onChanged: _setAutoDetect,
                    width: 46,
                    height: 28,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _keysList(context, apiKeys),
        ],
      ),
    );
  }

  String _strategyLabel(BuildContext context, LoadBalanceStrategy s) {
    final l10n = AppLocalizations.of(context)!;
    switch (s) {
      case LoadBalanceStrategy.priority:
        return l10n.multiKeyPageStrategyPriority;
      case LoadBalanceStrategy.leastUsed:
        return l10n.multiKeyPageStrategyLeastUsed;
      case LoadBalanceStrategy.random:
        return l10n.multiKeyPageStrategyRandom;
      case LoadBalanceStrategy.roundRobin:
        return l10n.multiKeyPageStrategyRoundRobin;
    }
  }

  Widget _strategyRow(BuildContext context, ProviderConfig cfg) {
    final cs = Theme.of(context).colorScheme;
    final strategy =
        cfg.keyManagement?.strategy ?? LoadBalanceStrategy.roundRobin;
    return _TactileRow(
      pressedScale: 1.00,
      onTap: _showStrategySheet,
      builder: (pressed) {
        final base = cs.onSurface;
        final target = pressed
            ? (Color.lerp(base, cs.surface, 0.55) ?? base)
            : base;
        return TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: target),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          builder: (context, color, _) {
            final c = color ?? base;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      AppLocalizations.of(context)!.multiKeyPageStrategyTitle,
                      style: TextStyle(fontSize: 15, color: c),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _strategyLabel(context, strategy),
                        style: TextStyle(fontSize: 15, color: c),
                      ),
                      const SizedBox(width: 6),
                      Icon(Lucide.ChevronRight, size: 16, color: c),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// Label of the pinned key, or "Automatic" when none (or it was deleted).
  String _pinnedKeyLabel(BuildContext context, ProviderConfig cfg) {
    final id = cfg.keyManagement?.selectedKeyId;
    for (final k in cfg.apiKeys ?? const <ApiKeyConfig>[]) {
      if (k.id == id) return ApiKeyLabel.displayName(k.name, k.key);
    }
    return AppLocalizations.of(context)!.multiKeyPagePinnedKeyAuto;
  }

  Widget _pinnedKeyRow(
    BuildContext context,
    ProviderConfig cfg,
    List<ApiKeyConfig> keys,
  ) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    return _TactileRow(
      pressedScale: 1.00,
      onTap: keys.isEmpty ? null : () => _showPinnedKeySheet(keys),
      builder: (pressed) {
        final c = pressed
            ? (Color.lerp(cs.onSurface, cs.surface, 0.55) ?? cs.onSurface)
            : cs.onSurface;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.multiKeyPagePinnedKey,
                  style: TextStyle(fontSize: 15, color: c),
                ),
              ),
              Expanded(
                child: Text(
                  _pinnedKeyLabel(context, cfg),
                  textAlign: TextAlign.end,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, color: c),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Lucide.ChevronRight, size: 16, color: c),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showPinnedKeySheet(List<ApiKeyConfig> keys) async {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final settings = context.read<SettingsProvider>();
    final old = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final current = old.keyManagement?.selectedKeyId;
    // '' stands for "automatic"; null means the sheet was dismissed.
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.overlaySurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        Widget option(String value, String label, {List<String>? tags}) {
          final selected = value.isEmpty
              ? !keys.any((k) => k.id == current)
              : value == current;
          return _TactileRow(
            pressedScale: 1.00,
            onTap: () => Navigator.of(ctx).pop(value),
            builder: (_) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15),
                    ),
                  ),
                  for (final t in tags ?? const <String>[]) ...[
                    const SizedBox(width: 6),
                    Text(t, style: TextStyle(fontSize: 12, color: cs.primary)),
                  ],
                  const Spacer(),
                  if (selected) Icon(Icons.check, color: cs.primary),
                ],
              ),
            ),
          );
        }

        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.7,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: cs.onSurface.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    l10n.multiKeyPagePinnedKeyHint,
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        option('', l10n.multiKeyPagePinnedKeyAuto),
                        for (final k in keys.where((k) => k.isEnabled))
                          option(
                            k.id,
                            ApiKeyLabel.displayName(k.name, k.key),
                            tags: ApiKeyLabel.badges(k),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (picked == null) return;
    final next = picked.isEmpty ? null : picked;
    if (next == current) return;
    // The sheet was open while keys could change; write onto the newest state.
    final latest = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final km = (latest.keyManagement ?? const KeyManagementConfig())
        .withSelectedKeyId(next);
    await settings.setProviderConfig(
      widget.providerKey,
      latest.copyWith(keyManagement: km),
    );
  }

  Widget _keysList(BuildContext context, List<ApiKeyConfig> keys) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    if (keys.isEmpty) {
      return SectionCard(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Center(child: Text(l10n.multiKeyPageNoKeys)),
          ),
        ],
      );
    }

    String mask(String key) {
      if (key.length <= 8) return key;
      return '${key.substring(0, 4)}••••${key.substring(key.length - 4)}';
    }

    Color statusColor(ApiKeyStatus st) {
      switch (st) {
        case ApiKeyStatus.active:
          return context.appColors.success;
        case ApiKeyStatus.disabled:
          return cs.onSurface.withValues(alpha: 0.6);
        case ApiKeyStatus.error:
          return cs.error;
        case ApiKeyStatus.rateLimited:
          return cs.tertiary;
      }
    }

    String statusText(ApiKeyStatus st) {
      switch (st) {
        case ApiKeyStatus.active:
          return l10n.multiKeyPageStatusActive;
        case ApiKeyStatus.disabled:
          return l10n.multiKeyPageStatusDisabled;
        case ApiKeyStatus.error:
          return l10n.multiKeyPageStatusError;
        case ApiKeyStatus.rateLimited:
          return l10n.multiKeyPageStatusRateLimited;
      }
    }

    return SectionCard(
      children: [
        for (int i = 0; i < keys.length; i++)
          _keyRow(
            context,
            keys[i],
            statusColor,
            statusText,
            mask,
            isTesting: _testingKeyId == keys[i].id,
            onTest: () => _onTestSingleKey(keys[i]),
          ),
      ],
    );
  }

  Widget _keyRow(
    BuildContext context,
    ApiKeyConfig k,
    Color Function(ApiKeyStatus) statusColor,
    String Function(ApiKeyStatus) statusText,
    String Function(String) mask, {
    bool isTesting = false,
    VoidCallback? onTest,
  }) {
    final cs = Theme.of(context).colorScheme;
    final name = k.name?.isNotEmpty == true ? k.name! : mask(k.key);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor(k.status).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    statusText(k.status),
                    style: TextStyle(
                      color: statusColor(k.status),
                      fontSize: 11,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    name,
                    style: TextStyle(fontWeight: AppFontWeights.semibold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                for (final tag in ApiKeyLabel.badges(k)) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      tag,
                      style: TextStyle(color: cs.primary, fontSize: 11),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          IosSwitch(
            value: k.isEnabled,
            onChanged: (v) async {
              // Haptics.soft();
              await _updateKey(k.copyWith(isEnabled: v));
            },
            width: 46,
            height: 28,
          ),
          const SizedBox(width: 6),
          if (isTesting)
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: cs.primary,
              ),
            )
          else if (onTest != null)
            _TactileIconButton(
              icon: Lucide.HeartPulse,
              color: cs.primary,
              semanticLabel: AppLocalizations.of(context)!.multiKeyPageDetect,
              onTap: onTest,
            ),
          const SizedBox(width: 4),
          _TactileIconButton(
            icon: Lucide.Pencil,
            color: cs.primary,
            semanticLabel: AppLocalizations.of(context)!.multiKeyPageEdit,
            onTap: () async {
              await _editKey(k);
            },
          ),
          const SizedBox(width: 4),
          _TactileIconButton(
            icon: Lucide.Trash2,
            color: cs.error,
            semanticLabel: AppLocalizations.of(context)!.multiKeyPageDelete,
            onTap: () async {
              await _deleteKey(k);
            },
          ),
        ],
      ),
    );
  }

  // iOS-style section container

  // Single row with label-left and custom trailing
  Widget _iosRow(
    BuildContext context, {
    required String label,
    Widget? trailing,
    GestureTapCallback? onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(fontSize: 15))),
          if (trailing != null)
            DefaultTextStyle.merge(
              style: TextStyle(color: cs.onSurface.withValues(alpha: 0.8)),
              child: trailing,
            ),
        ],
      ),
    );
    if (onTap != null) {
      return _TactileScale(onTap: onTap, child: row);
    }
    return row;
  }

  /// Writes the edited fields of [updated] onto the key with the same id.
  ///
  /// The record in [updated] was built from a row that may be older than the
  /// saved one, so only the editable fields are taken from it; status, usage
  /// and the counters stay as saved.
  Future<void> _updateKey(ApiKeyConfig updated) async {
    final settings = context.read<SettingsProvider>();
    final old = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final list = List<ApiKeyConfig>.from(old.apiKeys ?? const <ApiKeyConfig>[]);
    final idx = list.indexWhere((e) => e.id == updated.id);
    if (idx < 0) return;
    list[idx] = list[idx].withLabel(
      name: updated.name,
      multiplier: updated.multiplier,
      key: updated.key,
      priority: updated.priority,
      requestFormat: updated.requestFormat,
    );
    await settings.setProviderConfig(
      widget.providerKey,
      old.copyWith(apiKeys: list),
    );
  }

  Future<void> _deleteKey(ApiKeyConfig k) async {
    final settings = context.read<SettingsProvider>();
    final old = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final list = List<ApiKeyConfig>.from(old.apiKeys ?? const <ApiKeyConfig>[]);
    final idx = list.indexWhere((e) => e.id == k.id);
    if (idx < 0) return;
    final removed = list.removeAt(idx);
    final previousId = idx > 0 ? list[idx - 1].id : null;
    await settings.setProviderConfig(
      widget.providerKey,
      old.copyWith(apiKeys: list),
    );
    if (!mounted) return;
    showAppSnackBar(
      context,
      message: AppLocalizations.of(
        context,
      )!.multiKeyPageDeleteSnackbarDeletedOne,
      type: NotificationType.info,
      actionLabel: AppLocalizations.of(context)!.multiKeyPageUndo,
      onAction: () async {
        // Re-insert if user taps undo, back after the key that preceded it.
        final latest = settings.getProviderConfig(
          widget.providerKey,
          defaultName: widget.providerDisplayName,
        );
        final cur = List<ApiKeyConfig>.from(
          latest.apiKeys ?? const <ApiKeyConfig>[],
        );
        if (cur.any((e) => e.id == removed.id)) return;
        final previousIndex = previousId == null
            ? -1
            : cur.indexWhere((e) => e.id == previousId);
        final insertIndex = previousIndex + 1;
        cur.insert(
          insertIndex >= 0 && insertIndex <= cur.length
              ? insertIndex
              : cur.length,
          removed,
        );
        await settings.setProviderConfig(
          widget.providerKey,
          latest.copyWith(apiKeys: cur),
        );
        if (!mounted) return;
        showAppSnackBar(
          context,
          message: AppLocalizations.of(context)!.multiKeyPageUndoRestored,
          type: NotificationType.success,
          duration: const Duration(seconds: 2),
        );
      },
    );
  }

  Future<void> _editKey(ApiKeyConfig k) async {
    final settings = context.read<SettingsProvider>();
    final l10n = AppLocalizations.of(context)!;
    final updated = await _showEditKeySheet(k);
    if (updated == null) {
      return;
    }
    // Optional: prevent duplicate keys if key changed
    final cfg = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final list = List<ApiKeyConfig>.from(cfg.apiKeys ?? const <ApiKeyConfig>[]);
    final duplicate = list.any(
      (e) => e.id != k.id && e.key.trim() == updated.key.trim(),
    );
    if (duplicate) {
      if (!mounted) {
        return;
      }
      showAppSnackBar(
        context,
        message: l10n.multiKeyPageDuplicateKeyWarning,
        type: NotificationType.warning,
      );
      return;
    }
    await _updateKey(updated);
  }

  Future<void> _onAddKeys() async {
    final l10n = AppLocalizations.of(context)!;
    final settings = context.read<SettingsProvider>();
    final added = await _showAddKeysSheet();
    if (added == null) {
      return;
    }
    final cfg = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final existing = (cfg.apiKeys ?? const <ApiKeyConfig>[]);
    // Reject keys already saved and repeats inside one paste.
    final existingSet = existing.map((e) => e.key.trim()).toSet();
    final unique = <String>[];
    for (final k in added) {
      if (k.isEmpty) continue;
      if (!existingSet.add(k)) continue;
      unique.add(k);
    }
    if (unique.isEmpty) {
      if (!mounted) {
        return;
      }
      showAppSnackBar(context, message: l10n.multiKeyPageImportedSnackbar(0));
      return;
    }
    final newKeys = [
      ...existing,
      for (final s in unique) ApiKeyConfig.create(s),
    ];
    await settings.setProviderConfig(
      widget.providerKey,
      cfg.copyWith(apiKeys: newKeys, multiKeyEnabled: true),
    );
    if (!mounted) return;
    showAppSnackBar(
      context,
      message: l10n.multiKeyPageImportedSnackbar(unique.length),
      type: NotificationType.success,
    );

    // Probing new keys is opt-in per provider; the Detect button always works.
    if ((cfg.keyManagement?.autoDetectEnabled ?? false) == true) {
      await _detectOnly(keys: unique, auto: true);
    }
  }

  Future<void> _onTestSingleKey(ApiKeyConfig key) async {
    if (_detecting || _testingKeyId != null) return;
    final settings = context.read<SettingsProvider>();
    final cfg = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final models = cfg.models;
    if (_detectModelId == null) {
      if (models.isEmpty) {
        if (!mounted) return;
        showAppSnackBar(
          context,
          message: AppLocalizations.of(context)!.multiKeyPagePleaseAddModel,
          type: NotificationType.warning,
        );
        return;
      }
      _detectModelId = models.first;
    }
    setState(() => _testingKeyId = key.id);
    try {
      final list = List<ApiKeyConfig>.from(
        cfg.apiKeys ?? const <ApiKeyConfig>[],
      );
      final toTest = list
          .where((e) => e.id == key.id && _isProbeTarget(e))
          .toList();
      await _probeKeys(settings, cfg, toTest, _detectModelId!);
    } finally {
      if (mounted) setState(() => _testingKeyId = null);
    }
  }

  List<String> _splitKeys(String raw) {
    final s = raw.replaceAll(',', ' ').trim();
    return s
        .split(RegExp(r'\s+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  Future<void> _onDetect() async {
    if (_detecting) return;
    final settings = context.read<SettingsProvider>();
    final cfg = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final models = cfg.models;
    if (_detectModelId == null) {
      if (models.isEmpty) {
        if (!mounted) return;
        showAppSnackBar(
          context,
          message: AppLocalizations.of(context)!.multiKeyPagePleaseAddModel,
          type: NotificationType.warning,
        );
        return;
      }
      _detectModelId = models.first;
    }
    setState(() => _detecting = true);
    try {
      await _detectAllForModel(_detectModelId!);
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  Future<void> _onPickDetectModel() async {
    final sel = await showModelSelector(
      context,
      limitProviderKey: widget.providerKey,
      initialProviderKey: _detectModelId == null ? null : widget.providerKey,
      initialModelId: _detectModelId,
    );
    if (sel != null) {
      setState(() => _detectModelId = sel.modelId);
    }
  }

  Future<void> _onDeleteAllErrorKeys() async {
    final settings = context.read<SettingsProvider>();
    final cfg = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final keys = List<ApiKeyConfig>.from(cfg.apiKeys ?? const <ApiKeyConfig>[]);
    final errorKeys = keys
        .where((e) => e.status == ApiKeyStatus.error)
        .toList();
    if (errorKeys.isEmpty) {
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text(l10n.multiKeyPageDeleteErrorsConfirmTitle),
          content: Text(l10n.multiKeyPageDeleteErrorsConfirmContent),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.multiKeyPageCancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: TextButton.styleFrom(foregroundColor: cs.error),
              child: Text(l10n.multiKeyPageDelete),
            ),
          ],
        );
      },
    );
    if (ok != true) return;
    final remain = keys.where((e) => e.status != ApiKeyStatus.error).toList();
    await settings.setProviderConfig(
      widget.providerKey,
      cfg.copyWith(apiKeys: remain),
    );
    if (!mounted) return;
    showAppSnackBar(
      context,
      message: AppLocalizations.of(
        context,
      )!.multiKeyPageDeletedErrorsSnackbar(errorKeys.length),
      type: NotificationType.success,
    );
  }

  Future<void> _showStrategySheet() async {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final settings = context.read<SettingsProvider>();
    final old = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final current =
        old.keyManagement?.strategy ?? LoadBalanceStrategy.roundRobin;
    String labelFor(LoadBalanceStrategy s) {
      switch (s) {
        case LoadBalanceStrategy.priority:
          return l10n.multiKeyPageStrategyPriority;
        case LoadBalanceStrategy.leastUsed:
          return l10n.multiKeyPageStrategyLeastUsed;
        case LoadBalanceStrategy.random:
          return l10n.multiKeyPageStrategyRandom;
        case LoadBalanceStrategy.roundRobin:
          return l10n.multiKeyPageStrategyRoundRobin;
      }
    }

    final selected = await showModalBottomSheet<LoadBalanceStrategy>(
      context: context,
      backgroundColor: context.overlaySurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.onSurface.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(height: 12),
                // Only show Round Robin and Random for now
                for (final s in <LoadBalanceStrategy>[
                  LoadBalanceStrategy.roundRobin,
                  LoadBalanceStrategy.random,
                ])
                  _TactileRow(
                    pressedScale: 1.00,
                    onTap: () => Navigator.of(ctx).pop(s),
                    builder: (pressed) {
                      final base = cs.onSurface;
                      final target = pressed
                          ? (Color.lerp(base, cs.surface, 0.55) ?? base)
                          : base;
                      return TweenAnimationBuilder<Color?>(
                        tween: ColorTween(end: target),
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        builder: (context, color, _) {
                          final c = color ?? base;
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    labelFor(s),
                                    style: TextStyle(fontSize: 15, color: c),
                                  ),
                                ),
                                if (s == current)
                                  Icon(Icons.check, color: cs.primary),
                              ],
                            ),
                          );
                        },
                      );
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (selected != null && selected != current) {
      // The sheet was open while keys could change; write onto the newest state.
      final latest = settings.getProviderConfig(
        widget.providerKey,
        defaultName: widget.providerDisplayName,
      );
      final km = (latest.keyManagement ?? const KeyManagementConfig()).copyWith(
        strategy: selected,
      );
      await settings.setProviderConfig(
        widget.providerKey,
        latest.copyWith(keyManagement: km),
      );
    }
  }

  Future<List<String>?> _showAddKeysSheet() async {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final inputCtrl = TextEditingController();
    final result = await showModalBottomSheet<List<String>?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.overlaySurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 12,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: cs.onSurface.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 36,
                  child: Stack(
                    children: [
                      Align(
                        alignment: Alignment.center,
                        child: Text(
                          l10n.multiKeyPageAdd,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: AppFontWeights.semibold,
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: _TactileIconButton(
                          icon: Lucide.X,
                          color: cs.onSurface,
                          onTap: () => Navigator.of(ctx).maybePop(),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: inputCtrl,
                  minLines: 3,
                  maxLines: 6,
                  decoration: InputDecoration(
                    hintText: l10n.multiKeyPageAddHint,
                    filled: true,
                    fillColor: context.appColors.surfaceCard,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.4),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.4),
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: cs.primary.withValues(alpha: 0.5),
                      ),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: IosTileButton(
                    label: l10n.multiKeyPageAdd,
                    icon: Lucide.Plus,
                    backgroundColor: cs.primary,
                    onTap: () =>
                        Navigator.of(ctx).pop(_splitKeys(inputCtrl.text)),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    return result;
  }

  Future<ApiKeyConfig?> _showEditKeySheet(ApiKeyConfig k) async {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final aliasCtrl = TextEditingController(text: k.name ?? '');
    final keyCtrl = TextEditingController(text: k.key);
    final priCtrl = TextEditingController(text: k.priority.toString());
    final multCtrl = TextEditingController(
      text: k.multiplier == null
          ? ''
          : ApiKeyLabel.formatMultiplier(k.multiplier).replaceAll('×', ''),
    );
    var format = k.requestFormat;
    String? errorText;

    InputDecoration fieldDecoration(String hint) => InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: context.appColors.surfaceCard,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: cs.primary.withValues(alpha: 0.5)),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    );

    final updated = await showModalBottomSheet<ApiKeyConfig?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.overlaySurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 12,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: cs.onSurface.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 36,
                    child: Stack(
                      children: [
                        Align(
                          alignment: Alignment.center,
                          child: Text(
                            l10n.multiKeyPageEdit,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: AppFontWeights.semibold,
                            ),
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: _TactileIconButton(
                            icon: Lucide.X,
                            color: cs.onSurface,
                            onTap: () => Navigator.of(ctx).maybePop(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: aliasCtrl,
                    maxLength: ApiKeyLabel.maxNameLength,
                    decoration: fieldDecoration(l10n.multiKeyPageAlias),
                  ),
                  const SizedBox(height: 4),
                  TextField(
                    controller: keyCtrl,
                    decoration: fieldDecoration(l10n.multiKeyPageKey),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: priCtrl,
                    keyboardType: TextInputType.number,
                    decoration: fieldDecoration(l10n.multiKeyPagePriority),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: multCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: fieldDecoration(l10n.multiKeyPageMultiplier),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    l10n.multiKeyPageRequestFormat,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: AppFontWeights.semibold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.multiKeyPageRequestFormatHint,
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final f in <KeyRequestFormat?>[
                        null,
                        ...KeyRequestFormat.values,
                      ])
                        ChoiceChip(
                          label: Text(
                            f == null
                                ? l10n.multiKeyPageRequestFormatFollow
                                : ApiKeyLabel.requestFormatLabel(f),
                          ),
                          selected: format == f,
                          onSelected: (_) => setSheetState(() => format = f),
                        ),
                    ],
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 12),
                    Text(errorText!, style: TextStyle(color: cs.error)),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: IosTileButton(
                      label: l10n.multiKeyPageSave,
                      icon: Lucide.Check,
                      backgroundColor: cs.primary,
                      onTap: () {
                        final alias = aliasCtrl.text.trim();
                        if (!ApiKeyLabel.isValidName(alias)) {
                          setSheetState(
                            () => errorText = l10n.multiKeyPageAliasTooLong,
                          );
                          return;
                        }
                        final multText = multCtrl.text.trim();
                        final mult = ApiKeyLabel.parseMultiplier(multText);
                        if (multText.isNotEmpty && mult == null) {
                          setSheetState(
                            () =>
                                errorText = l10n.multiKeyPageMultiplierInvalid,
                          );
                          return;
                        }
                        final p =
                            int.tryParse(priCtrl.text.trim()) ?? k.priority;
                        Navigator.of(ctx).pop(
                          k.withLabel(
                            name: alias.isEmpty ? null : alias,
                            multiplier: mult,
                            key: keyCtrl.text.trim(),
                            priority: p.clamp(1, 10),
                            requestFormat: format,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return updated;
  }

  Future<void> _detectOnly({
    required List<String> keys,
    bool auto = false,
  }) async {
    final settings = context.read<SettingsProvider>();
    final cfg = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final models = cfg.models;
    if (_detectModelId == null) {
      if (models.isEmpty) {
        showAppSnackBar(
          context,
          message: AppLocalizations.of(context)!.multiKeyPagePleaseAddModel,
          type: NotificationType.warning,
        );
        return;
      }
      _detectModelId = models.first;
    }
    final list = List<ApiKeyConfig>.from(cfg.apiKeys ?? const <ApiKeyConfig>[]);
    final toTest = list
        .where((e) => keys.contains(e.key) && _isProbeTarget(e))
        .toList();
    await _probeKeys(settings, cfg, toTest, _detectModelId!, auto: auto);
  }

  Future<void> _detectAllForModel(String modelId) async {
    final settings = context.read<SettingsProvider>();
    final cfg = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final list = List<ApiKeyConfig>.from(cfg.apiKeys ?? const <ApiKeyConfig>[]);
    await _probeKeys(
      settings,
      cfg,
      list.where(_isProbeTarget).toList(),
      modelId,
    );
  }

  /// Keys the user still owns: a key that is switched off or disabled by hand
  /// is never probed and never re-enabled by a probe.
  static bool _isProbeTarget(ApiKeyConfig key) =>
      key.isEnabled && key.status != ApiKeyStatus.disabled;

  /// Whether this provider probes newly added keys by itself.
  bool _autoDetectOn(SettingsProvider settings) =>
      settings
          .getProviderConfig(
            widget.providerKey,
            defaultName: widget.providerDisplayName,
          )
          .keyManagement
          ?.autoDetectEnabled ==
      true;

  /// Stores the choice on this provider and drops automatic batches queued
  /// under the previous choice.
  Future<void> _setAutoDetect(bool enabled) async {
    final settings = context.read<SettingsProvider>();
    final latest = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    final km = (latest.keyManagement ?? const KeyManagementConfig())
        .withAutoDetect(enabled);
    MultiKeyAutoDetectEpoch.observe(widget.providerKey, enabled);
    await settings.setProviderConfig(
      widget.providerKey,
      latest.copyWith(keyManagement: km),
    );
  }

  /// Runs one probe, or queues it behind the automatic probes still running.
  ///
  /// Automatic batches are queued rather than merged so adding several keys at
  /// once never probes them in parallel; every batch still lands its own keys.
  /// The switch epoch is stamped here, at enqueue time: a batch queued under an
  /// older choice must never send requests after the user flipped the switch.
  /// [settings] travels with the queue, so a batch that starts after this page
  /// was closed still writes the results of the keys it already tested.
  Future<void> _probeKeys(
    SettingsProvider settings,
    ProviderConfig base,
    List<ApiKeyConfig> toTest,
    String modelId, {
    bool auto = false,
  }) {
    if (toTest.isEmpty) return Future<void>.value();
    if (!auto) return _runProbe(settings, base, toTest, modelId);
    final epoch = MultiKeyAutoDetectEpoch.observe(
      widget.providerKey,
      _autoDetectOn(settings),
    );
    final next = (_autoProbeTail ?? Future<void>.value()).then(
      (_) => _runProbe(
        settings,
        base,
        toTest,
        modelId,
        auto: true,
        autoEpoch: epoch,
      ),
    );
    _autoProbeTail = next.catchError((Object _) {});
    return next;
  }

  Future<void> _runProbe(
    SettingsProvider settings,
    ProviderConfig base,
    List<ApiKeyConfig> toTest,
    String modelId, {
    bool auto = false,
    int? autoEpoch,
  }) async {
    final epoch = autoEpoch ?? 0;
    // A batch queued before the switch changed sends nothing, even when the
    // switch is on again by the time it would start.
    if (auto &&
        (!_autoDetectOn(settings) ||
            MultiKeyAutoDetectEpoch.current(widget.providerKey) != epoch)) {
      return;
    }
    final batch = MultiKeyProbeGeneration.begin(
      widget.providerKey,
      toTest.map((k) => k.id),
      auto: auto,
      autoEpoch: epoch,
    );
    if (auto) setState(() => _detecting = true);
    try {
      final outcomes = await runKeyProbe(
        base: base,
        keys: toTest,
        modelId: modelId,
        // Auto probing stops as soon as the switch or its epoch changes.
        shouldContinue: auto
            ? () =>
                  _autoDetectOn(settings) &&
                  MultiKeyAutoDetectEpoch.current(widget.providerKey) == epoch
            : null,
        // Test the key as it is saved now, not as it looked when it was queued.
        resolve: (target) {
          final latest = settings.getProviderConfig(
            widget.providerKey,
            defaultName: widget.providerDisplayName,
          );
          for (final key in latest.apiKeys ?? const <ApiKeyConfig>[]) {
            if (key.id == target.id) return key;
          }
          return null;
        },
      );
      await applyKeyProbeOutcomes(
        settings,
        batch,
        displayName: widget.providerDisplayName,
        outcomes: outcomes,
      );
    } finally {
      // Reset the indicator even when the write-back fails.
      if (auto && mounted) setState(() => _detecting = false);
    }
  }
}

// A scale-on-tap wrapper for iOS-like lightweight feedback (no ripple)
class _TactileScale extends StatefulWidget {
  const _TactileScale({required this.child, this.onTap});
  final Widget child;
  final VoidCallback? onTap;

  @override
  State<_TactileScale> createState() => _TactileScaleState();
}

class _TactileScaleState extends State<_TactileScale> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null ? null : (_) => _setPressed(true),
      onTapUp: widget.onTap == null ? null : (_) => _setPressed(false),
      onTapCancel: widget.onTap == null ? null : () => _setPressed(false),
      onTap: widget.onTap == null
          ? null
          : () {
              if (context.read<SettingsProvider>().hapticsOnListItemTap) {
                Haptics.soft();
              }
              widget.onTap!.call();
            },
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

// Icon-only, no-border, iOS-like tactile icon button
class _TactileIconButton extends StatefulWidget {
  const _TactileIconButton({
    required this.icon,
    required this.color,
    required this.onTap,
    this.onLongPress,
    this.semanticLabel,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? semanticLabel;

  @override
  State<_TactileIconButton> createState() => _TactileIconButtonState();
}

class _TactileIconButtonState extends State<_TactileIconButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final base = widget.color;
    final pressColor = base.withValues(alpha: 0.7);
    final icon = Icon(
      widget.icon,
      size: 22,
      color: _pressed ? pressColor : base,
      semanticLabel: widget.semanticLabel,
    );

    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: () {
          // Haptics.light();
          widget.onTap();
        },
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                Haptics.light();
                widget.onLongPress!.call();
              },
        child: AnimatedScale(
          scale: _pressed ? 0.95 : 1.0,
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeOut,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: icon,
          ),
        ),
      ),
    );
  }
}

// Builder-based tactile wrapper to expose pressed state and optional scale
class _TactileRow extends StatefulWidget {
  const _TactileRow({
    required this.builder,
    this.onTap,
    this.pressedScale = 0.97,
  });
  final Widget Function(bool pressed) builder;
  final VoidCallback? onTap;
  final double pressedScale;

  @override
  State<_TactileRow> createState() => _TactileRowState();
}

class _TactileRowState extends State<_TactileRow> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null ? null : (_) => _setPressed(true),
      onTapUp: widget.onTap == null ? null : (_) => _setPressed(false),
      onTapCancel: widget.onTap == null ? null : () => _setPressed(false),
      onTap: widget.onTap == null
          ? null
          : () {
              Haptics.soft();
              widget.onTap!.call();
            },
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: widget.builder(_pressed),
      ),
    );
  }
}
