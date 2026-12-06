import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/providers/settings_provider.dart';
import '../core/providers/model_provider.dart';
import '../core/services/multi_key_models.dart';
import '../l10n/app_localizations.dart';
import '../icons/lucide_adapter.dart' as lucide;
import '../utils/brand_assets.dart';
import '../utils/model_grouping.dart';
import '../shared/widgets/model_tag_wrap.dart';
import '../theme/app_font_weights.dart';
import 'package:Kelivo/theme/app_semantic_colors.dart';

Future<void> showModelFetchDialog(
  BuildContext context, {
  required String providerKey,
  required String providerDisplayName,
}) async {
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'model-fetch-dialog',
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.25),
    pageBuilder: (ctx, _, __) {
      return _ModelFetchDialogBody(
        providerKey: providerKey,
        providerDisplayName: providerDisplayName,
      );
    },
    transitionBuilder: (ctx, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.98, end: 1).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _ModelFetchDialogBody extends StatefulWidget {
  const _ModelFetchDialogBody({
    required this.providerKey,
    required this.providerDisplayName,
  });
  final String providerKey;
  final String providerDisplayName;

  @override
  State<_ModelFetchDialogBody> createState() => _ModelFetchDialogBodyState();
}

class _ModelFetchDialogBodyState extends State<_ModelFetchDialogBody> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _loading = true;
  String _error = '';
  List<ModelSpec> _items = const [];
  final Map<String, bool> _collapsed = <String, bool>{};

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final settings = context.read<SettingsProvider>();
    final cfg = settings.getProviderConfig(
      widget.providerKey,
      defaultName: widget.providerDisplayName,
    );
    try {
      final list = await listModelsAndRecordKeyTags(
        settings,
        widget.providerKey,
        cfg,
      );
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
        _error = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _items = const [];
        _loading = false;
        _error = '$e';
      });
    }
  }

  String _groupFor(BuildContext context, ModelSpec m) {
    final l10n = AppLocalizations.of(context)!;
    return ModelGrouping.groupFor(
      m,
      embeddingsLabel: l10n.providerDetailPageEmbeddingsGroupTitle,
      otherLabel: l10n.providerDetailPageOtherModelsGroupTitle,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = AppLocalizations.of(context)!;
    // Selection lives in settings; select the model list so a change elsewhere
    // repaints the dialog and clicking never works from a stale copy.
    final selected = context
        .select<SettingsProvider, List<String>>(
          (settings) => settings
              .getProviderConfig(
                widget.providerKey,
                defaultName: widget.providerDisplayName,
              )
              .models,
        )
        .toSet();

    // Compute header filtered list and selection state for toggle icon
    final headerQuery = _searchCtrl.text.trim().toLowerCase();
    final headerFiltered = <ModelSpec>[
      for (final m in _items)
        if (headerQuery.isEmpty ||
            m.id.toLowerCase().contains(headerQuery) ||
            m.displayName.toLowerCase().contains(headerQuery))
          m,
    ];
    final bool allHeaderFilteredSelected =
        headerFiltered.isNotEmpty &&
        headerFiltered.every((m) => selected.contains(m.id));

    final dialog = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: 520,
          maxWidth: 860,
          maxHeight: 720,
        ),
        child: Material(
          color: context.overlaySurface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: isDark
                  ? cs.onSurface.withValues(alpha: 0.08)
                  : cs.outlineVariant.withValues(alpha: 0.25),
              width: 1,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Title bar with inset divider
                Container(
                  height: 48,
                  decoration: BoxDecoration(color: context.overlaySurface),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${widget.providerDisplayName} ${l10n.providerDetailPageModelsTab}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: AppFontWeights.emphasis,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.mcpPageClose,
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: Icon(
                            lucide.Lucide.X,
                            size: 20,
                            color: cs.onSurface.withValues(alpha: 0.9),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Body area uses desktop surface background
                Expanded(
                  child: Container(
                    color: context.overlaySurface,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                          child: TextField(
                            controller: _searchCtrl,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              hintText: l10n.providerDetailPageFilterHint,
                              isDense: true,
                              filled: true,
                              fillColor: context.appColors.surfaceFill,
                              prefixIcon: Icon(
                                lucide.Lucide.Search,
                                size: 18,
                                color: cs.onSurface.withValues(alpha: 0.7),
                              ),
                              suffixIcon: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Tooltip(
                                    message: allHeaderFilteredSelected
                                        ? l10n.mcpAssistantSheetClearAll
                                        : l10n.mcpAssistantSheetSelectAll,
                                    child: AnimatedSwitcher(
                                      duration: const Duration(
                                        milliseconds: 180,
                                      ),
                                      switchInCurve: Curves.easeOutCubic,
                                      switchOutCurve: Curves.easeInCubic,
                                      transitionBuilder: (child, anim) =>
                                          FadeTransition(
                                            opacity: anim,
                                            child: ScaleTransition(
                                              scale: Tween<double>(
                                                begin: 0.92,
                                                end: 1,
                                              ).animate(anim),
                                              child: child,
                                            ),
                                          ),
                                      child: IconButton(
                                        key: ValueKey(
                                          allHeaderFilteredSelected
                                              ? 'deselect-all'
                                              : 'select-all',
                                        ),
                                        icon: Icon(
                                          allHeaderFilteredSelected
                                              ? lucide.Lucide.Square
                                              : lucide.Lucide.CheckSquare,
                                          size: 18,
                                          color: cs.onSurface.withValues(
                                            alpha: 0.7,
                                          ),
                                        ),
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                          minWidth: 40,
                                          minHeight: 36,
                                        ),
                                        onPressed: () async {
                                          final settings = context
                                              .read<SettingsProvider>();
                                          final cfg = settings
                                              .getProviderConfig(
                                                widget.providerKey,
                                                defaultName:
                                                    widget.providerDisplayName,
                                              );
                                          if (headerFiltered.isEmpty) return;
                                          final List<String> next;
                                          if (allHeaderFilteredSelected) {
                                            // Deselect all filtered
                                            final toRemove = headerFiltered
                                                .map((m) => m.id)
                                                .toSet();
                                            next = cfg.models
                                                .where(
                                                  (id) =>
                                                      !toRemove.contains(id),
                                                )
                                                .toList();
                                          } else {
                                            // Select all filtered
                                            final setIds = cfg.models.toSet();
                                            setIds.addAll(
                                              headerFiltered.map((m) => m.id),
                                            );
                                            next = setIds.toList();
                                          }
                                          await settings.setProviderConfig(
                                            widget.providerKey,
                                            cfg.copyWith(models: next),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                  Tooltip(
                                    message: l10n.modelFetchInvertTooltip,
                                    child: IconButton(
                                      icon: Icon(
                                        lucide.Lucide.Repeat,
                                        size: 18,
                                        color: cs.onSurface.withValues(
                                          alpha: 0.7,
                                        ),
                                      ),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 40,
                                        minHeight: 36,
                                      ),
                                      onPressed: () async {
                                        final settings = context
                                            .read<SettingsProvider>();
                                        final cfg = settings.getProviderConfig(
                                          widget.providerKey,
                                          defaultName:
                                              widget.providerDisplayName,
                                        );
                                        if (headerFiltered.isEmpty) return;
                                        final current = cfg.models.toSet();
                                        for (final m in headerFiltered) {
                                          if (current.contains(m.id)) {
                                            current.remove(m.id);
                                          } else {
                                            current.add(m.id);
                                          }
                                        }
                                        final next = current.toList();
                                        await settings.setProviderConfig(
                                          widget.providerKey,
                                          cfg.copyWith(models: next),
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: Colors.transparent,
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: Colors.transparent,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: cs.primary.withValues(alpha: 0.4),
                                ),
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: _loading
                              ? const Center(child: CircularProgressIndicator())
                              : _error.isNotEmpty
                              ? Center(
                                  child: Text(
                                    _error,
                                    style: TextStyle(color: cs.error),
                                  ),
                                )
                              : _buildList(context, selected),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Material(type: MaterialType.transparency, child: dialog);
  }

  Widget _buildList(BuildContext context, Set<String> selected) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = <ModelSpec>[
      for (final m in _items)
        if (q.isEmpty ||
            m.id.toLowerCase().contains(q) ||
            m.displayName.toLowerCase().contains(q))
          m,
    ];

    final Map<String, List<ModelSpec>> grouped = {};
    for (final m in filtered) {
      final g = _groupFor(context, m);
      (grouped[g] ??= []).add(m);
    }
    final groupKeys = grouped.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    if (groupKeys.isEmpty) {
      return const Center(child: Text(''));
    }

    // Group headers and model rows share one flat index so the list stays
    // lazy: only the rows inside the viewport are built.
    final entries = <Object>[];
    for (final g in groupKeys) {
      entries.add(g);
      if (_collapsed[g] != true) entries.addAll(grouped[g]!);
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        if (entry is String) {
          return _groupHeader(context, entry, grouped[entry]!, selected);
        }
        final model = entry as ModelSpec;
        return _modelRow(context, model, added: selected.contains(model.id));
      },
    );
  }

  /// Collapsible group header with the add/remove-all action.
  Widget _groupHeader(
    BuildContext context,
    String group,
    List<ModelSpec> models,
    Set<String> selected,
  ) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final allAdded = models.every((m) => selected.contains(m.id));
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
      child: _TactileRow(
        onTap: () =>
            setState(() => _collapsed[group] = !(_collapsed[group] == true)),
        builder: (_) {
          return Container(
            decoration: BoxDecoration(
              color: context.appColors.surfaceFill,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 28,
                    child: Center(
                      child: AnimatedRotation(
                        turns: (_collapsed[group] == true) ? 0.0 : 0.25,
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        child: Icon(
                          lucide.Lucide.ChevronRight,
                          size: 18,
                          color: cs.onSurface.withValues(alpha: 0.7),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      group,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: AppFontWeights.emphasis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: allAdded
                        ? l10n.providerDetailPageRemoveGroupTooltip
                        : l10n.providerDetailPageAddGroupTooltip,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 36,
                    ),
                    icon: Icon(
                      allAdded ? lucide.Lucide.Minus : lucide.Lucide.Plus,
                      size: 18,
                      color: cs.onSurface.withValues(alpha: 0.75),
                    ),
                    onPressed: () async {
                      final settings = context.read<SettingsProvider>();
                      final old = settings.getProviderConfig(
                        widget.providerKey,
                        defaultName: widget.providerDisplayName,
                      );
                      final List<String> next;
                      if (allAdded) {
                        final toRemove = models.map((m) => m.id).toSet();
                        next = old.models
                            .where((id) => !toRemove.contains(id))
                            .toList();
                      } else {
                        // A set keeps a double click before the rebuild from
                        // duplicating ids.
                        next =
                            (old.models.toSet()
                                  ..addAll(models.map((m) => m.id)))
                                .toList();
                      }
                      await settings.setProviderConfig(
                        widget.providerKey,
                        old.copyWith(models: next),
                      );
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _modelRow(BuildContext context, ModelSpec m, {required bool added}) {
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: _TactileRow(
        builder: (_) => Container(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(10)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  child: Center(child: _BrandAvatar(name: m.id, size: 24)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(m.displayName, style: TextStyle(fontSize: 13.5)),
                      const SizedBox(height: 4),
                      ModelCapsulesRow(model: m),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 36,
                  ),
                  onPressed: () async {
                    final settings = context.read<SettingsProvider>();
                    final old = settings.getProviderConfig(
                      widget.providerKey,
                      defaultName: widget.providerDisplayName,
                    );
                    // Decide on the newest saved list, not the build snapshot.
                    final models = old.models.toSet();
                    if (!models.remove(m.id)) models.add(m.id);
                    await settings.setProviderConfig(
                      widget.providerKey,
                      old.copyWith(models: models.toList()),
                    );
                  },
                  icon: Icon(
                    added ? lucide.Lucide.Minus : lucide.Lucide.Plus,
                    size: 18,
                    color: cs.onSurface.withValues(alpha: 0.75),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TactileRow extends StatefulWidget {
  const _TactileRow({required this.builder, this.onTap});
  final Widget Function(bool pressed) builder;
  final VoidCallback? onTap;
  @override
  State<_TactileRow> createState() => _TactileRowState();
}

class _TactileRowState extends State<_TactileRow> {
  bool _pressed = false;
  bool _hovered = false;
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final overlay = () {
      if (_pressed) {
        return Theme.of(
          context,
        ).colorScheme.onSurface.withValues(alpha: isDark ? 0.08 : 0.06);
      }
      if (_hovered) {
        return Theme.of(
          context,
        ).colorScheme.onSurface.withValues(alpha: isDark ? 0.04 : 0.03);
      }
      return Colors.transparent;
    }();
    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          duration: const Duration(milliseconds: 120),
          scale: _pressed ? 0.98 : 1,
          child: Stack(
            children: [
              widget.builder(_pressed),
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: overlay,
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrandAvatar extends StatelessWidget {
  const _BrandAvatar({required this.name, this.size = 20});
  final String name;
  final double size;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final asset = BrandAssets.assetForName(name);
    Widget inner;
    if (asset != null) {
      if (asset.endsWith('.svg')) {
        final ColorFilter? tint =
            (isDark && BrandAssets.assetNeedsDarkInvert(asset))
            ? ColorFilter.mode(cs.onSurface, BlendMode.srcIn)
            : null;
        inner = SvgPicture.asset(
          asset,
          width: size * 0.62,
          height: size * 0.62,
          colorFilter: tint,
        );
      } else {
        inner = Image.asset(
          asset,
          width: size * 0.62,
          height: size * 0.62,
          fit: BoxFit.contain,
        );
      }
    } else {
      inner = Text(
        name.isNotEmpty ? name.characters.first.toUpperCase() : '?',
        style: TextStyle(
          color: cs.primary,
          fontWeight: AppFontWeights.emphasis,
          fontSize: size * 0.42,
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: isDark ? 0.18 : 0.1),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: inner,
    );
  }
}
