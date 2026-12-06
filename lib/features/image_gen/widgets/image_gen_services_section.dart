// Nova: Settings → Image services. Image providers, the models under them, and
// whether the agent must ask before generating.
//
// Shared by the mobile page (image_gen_services_page.dart) and the desktop
// pane (desktop/setting/image_gen_services_pane.dart); built from the voice
// services' widgets so it looks like its neighbours.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/models/image_param_definition.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/services/image_gen/image_gen_params.dart';
import '../../../core/services/image_gen/image_gen_provider_config.dart';
import '../../../core/services/image_gen/image_gen_service_config.dart';
import '../../../core/services/model_override_payload_parser.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_switch.dart';
import '../../../theme/app_font_weights.dart';
import '../../../theme/app_semantic_colors.dart';
import '../../provider/widgets/provider_endpoints.dart' show isValidEndpointUrl;
import '../../settings/widgets/custom_theme_widgets.dart'
    show showCustomThemeConfirmDialog;
import '../../settings/widgets/voice_service_widgets.dart';
import 'image_params_panel.dart' show ImageParamsPanel, showImageParamsPanel;

class ImageGenServicesSection extends StatelessWidget {
  const ImageGenServicesSection({super.key, this.desktop = false});

  final bool desktop;

  Future<void> _addProvider(BuildContext context) async {
    final settings = context.read<SettingsProvider>();
    final created = await showImageGenProviderEditor(
      context,
      desktop: desktop,
      existing: settings.imageGenProviders,
    );
    if (created == null) return;
    await settings.setImageGenProviders([
      ...settings.imageGenProviders,
      created,
    ]);
  }

  Future<void> _editProvider(
    BuildContext context,
    ImageGenProviderConfig provider,
  ) async {
    final settings = context.read<SettingsProvider>();
    final edited = await showImageGenProviderEditor(
      context,
      desktop: desktop,
      existing: settings.imageGenProviders,
      initial: provider,
    );
    if (edited == null) return;
    await _replaceProvider(settings, edited);
  }

  Future<void> _replaceProvider(
    SettingsProvider settings,
    ImageGenProviderConfig provider,
  ) => settings.setImageGenProviders([
    for (final p in settings.imageGenProviders)
      p.id == provider.id ? provider : p,
  ]);

  Future<void> _deleteProvider(
    BuildContext context,
    ImageGenProviderConfig provider,
  ) async {
    final settings = context.read<SettingsProvider>();
    final l10n = AppLocalizations.of(context)!;
    final ok = await showCustomThemeConfirmDialog(
      context,
      message: l10n.novaImageProviderDeleteConfirm(provider.name),
    );
    if (!ok) return;
    // Parameters of a deleted provider stay in storage untouched: old data is
    // only ever read (see _legacyModel), so nothing is lost by deleting here.
    await settings.setImageGenProviders([
      for (final p in settings.imageGenProviders)
        if (p.id != provider.id) p,
    ]);
  }

  Future<void> _addModel(
    BuildContext context,
    ImageGenProviderConfig provider,
  ) async {
    final created = await showImageGenModelEditor(
      context,
      desktop: desktop,
      existing: provider.models,
    );
    if (created == null || !context.mounted) return;
    await _replaceProvider(
      context.read<SettingsProvider>(),
      provider.copyWith(models: [...provider.models, created]),
    );
  }

  Future<void> _editModel(
    BuildContext context,
    ImageGenProviderConfig provider,
    ImageGenModelConfig model,
  ) async {
    final edited = await showImageGenModelEditor(
      context,
      desktop: desktop,
      existing: provider.models,
      initial: model,
    );
    if (edited == null || !context.mounted) return;
    await _replaceProvider(
      context.read<SettingsProvider>(),
      provider.copyWith(
        models: [
          for (final m in provider.models) m.id == edited.id ? edited : m,
        ],
      ),
    );
  }

  Future<void> _deleteModel(
    BuildContext context,
    ImageGenProviderConfig provider,
    ImageGenModelConfig model,
  ) async {
    final settings = context.read<SettingsProvider>();
    final l10n = AppLocalizations.of(context)!;
    final ok = await showCustomThemeConfirmDialog(
      context,
      message: l10n.novaImageModelDeleteConfirm(model.label),
    );
    if (!ok) return;
    await _replaceProvider(
      settings,
      provider.copyWith(
        models: [
          for (final m in provider.models)
            if (m.id != model.id) m,
        ],
      ),
    );
  }

  Future<void> _setModelEnabled(
    SettingsProvider settings,
    ImageGenProviderConfig provider,
    ImageGenModelConfig model,
    bool enabled,
  ) => _replaceProvider(
    settings,
    provider.copyWith(
      models: [
        for (final m in provider.models)
          m.id == model.id ? m.copyWith(enabled: enabled) : m,
      ],
    ),
  );

  /// The parameters a model had before they moved onto the model entry, read
  /// (never written) from the old `nova-image-service:<id>` provider config.
  ImageGenModelConfig? _legacyModel(
    SettingsProvider settings,
    ImageGenModelConfig model,
  ) {
    final cfg = settings.providerConfigs[imageServiceProviderKey(model.id)];
    if (cfg == null) return null;
    final override = ModelOverridePayloadParser.modelOverride(
      cfg.modelOverrides,
      model.model,
    );
    if (override.isEmpty) return null;
    return ImageGenModelConfig.fromOverride(
      override,
      id: model.id,
      model: model.model,
    );
  }

  Future<void> _openParams(
    BuildContext context,
    ImageGenProviderConfig provider,
    ImageGenModelConfig model,
  ) {
    final settings = context.read<SettingsProvider>();
    final effective = model.withLegacy(_legacyModel(settings, model));
    final probe = ImageGenParams.configForService(
      ImageGenServiceConfig.resolve(provider, effective),
    );
    final modelId = model.model.trim();
    return showImageParamsPanel(
      context,
      child: ImageParamsPanel(
        modelLabel: model.label,
        specs: ImageGenParams.controlSpecsFor(probe, modelId),
        values: ImageGenParams.valuesFor(probe, modelId),
        customParams: ImageGenParams.customParamsFor(probe, modelId),
        presets: ImageGenParams.resolutionPresetsFor(probe, modelId),
        bodyRows: ImageGenParams.bodyRowsFor(probe, modelId),
        maxReferences: ImageGenParams.maxReferences(probe, modelId),
        reservedCustomKeys: ImageGenParams.reservedCustomKeys,
        onDraftChanged: (draft) => _saveModel(
          settings,
          provider.id,
          model.id,
          (m) => m.copyWith(
            params: Map<String, Object>.of(draft.values),
            customParams: List<ImageCustomParam>.of(draft.customParams),
            resolutionPresets: cleanResolutionPresets(draft.presets),
          ),
        ),
        onBodyChanged: (rows) => _saveModel(
          settings,
          provider.id,
          model.id,
          (m) => m.copyWith(
            body: [for (final row in rows) Map<String, String>.of(row)],
          ),
        ),
      ),
    );
  }

  Future<void> _saveModel(
    SettingsProvider settings,
    String providerId,
    String modelId,
    ImageGenModelConfig Function(ImageGenModelConfig model) change,
  ) => settings.setImageGenProviders([
    for (final p in settings.imageGenProviders)
      p.id == providerId
          ? p.copyWith(
              models: [
                for (final m in p.models)
                  if (m.id == modelId)
                    change(
                      // Adopt the old provider storage once, then own it: an
                      // empty draft must not bring it back on the next load.
                      m.paramsOwned
                          ? m
                          : m.withLegacy(_legacyModel(settings, m)),
                    ).copyWith(paramsOwned: true)
                  else
                    m,
              ],
            )
          : p,
  ]);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settings = context.watch<SettingsProvider>();
    final providers = settings.imageGenProviders;

    Widget card(ImageGenProviderConfig p) => _ProviderCard(
      key: ValueKey('image-gen-provider-${p.id}'),
      provider: p,
      desktop: desktop,
      onEdit: () => _editProvider(context, p),
      onDelete: () => _deleteProvider(context, p),
      onEnabled: (v) => _replaceProvider(settings, p.copyWith(enabled: v)),
      onAddModel: () => _addModel(context, p),
      onEditModel: (m) => _editModel(context, p, m),
      onDeleteModel: (m) => _deleteModel(context, p, m),
      onModelEnabled: (m, v) => _setModelEnabled(settings, p, m, v),
      onModelParams: (m) => _openParams(context, p, m),
    );

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: VoiceServiceSectionHeader(
            title: l10n.novaImageServicesTitle,
            addTooltip: l10n.novaImageProviderAdd,
            onAdd: () => _addProvider(context),
            desktop: desktop,
            first: true,
          ),
        ),
        if (desktop) const SliverToBoxAdapter(child: SizedBox(height: 12)),
        SliverToBoxAdapter(
          child: providers.isEmpty
              ? _EmptyState(desktop: desktop)
              : desktop
              ? Column(
                  children: [
                    for (final p in providers)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: card(p),
                      ),
                  ],
                )
              : VoiceServiceMobileCard(
                  children: [
                    for (var i = 0; i < providers.length; i++) ...[
                      if (i > 0) voiceServiceMobileDivider(context),
                      card(providers[i]),
                    ],
                  ],
                ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              desktop ? 0 : 12,
              desktop ? 16 : 18,
              6,
              6,
            ),
            child: Text(
              l10n.novaImageServicesAgentSection,
              style: TextStyle(
                fontSize: desktop ? 14 : 13,
                fontWeight: desktop
                    ? AppFontWeights.regular
                    : AppFontWeights.semibold,
                color: Theme.of(
                  context,
                ).colorScheme.onSurface.withValues(alpha: desktop ? 0.9 : 0.8),
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: _CardShell(
            desktop: desktop,
            child: _SwitchRow(
              title: l10n.novaImageServicesConfirmTitle,
              subtitle: l10n.novaImageServicesConfirmSubtitle,
              value: settings.imageGenConfirm,
              onChanged: settings.setImageGenConfirm,
            ),
          ),
        ),
      ],
    );
  }
}

/// A card: the mobile section card, or a bordered box on desktop.
class _CardShell extends StatelessWidget {
  const _CardShell({required this.desktop, required this.child});

  final bool desktop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!desktop) return VoiceServiceMobileCard(children: [child]);
    final colors = context.appColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.hairline, width: 0.6),
      ),
      child: child,
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.desktop});

  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    return _CardShell(
      desktop: desktop,
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: desktop ? 32 : 22,
          horizontal: 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.novaImageServicesEmptyTitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: cs.onSurface.withValues(alpha: 0.6),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              l10n.novaImageServicesEmptySubtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: cs.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One provider: its address and key, then the models that reuse them.
class _ProviderCard extends StatelessWidget {
  const _ProviderCard({
    super.key,
    required this.provider,
    required this.desktop,
    required this.onEdit,
    required this.onDelete,
    required this.onEnabled,
    required this.onAddModel,
    required this.onEditModel,
    required this.onDeleteModel,
    required this.onModelEnabled,
    required this.onModelParams,
  });

  final ImageGenProviderConfig provider;
  final bool desktop;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final ValueChanged<bool> onEnabled;
  final VoidCallback onAddModel;
  final ValueChanged<ImageGenModelConfig> onEditModel;
  final ValueChanged<ImageGenModelConfig> onDeleteModel;
  final void Function(ImageGenModelConfig model, bool enabled) onModelEnabled;
  final ValueChanged<ImageGenModelConfig> onModelParams;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final dim = provider.enabled ? 1.0 : 0.5;
    final header = VoiceServiceTactileRow(
      onTap: onEdit,
      haptics: true,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Row(
          children: [
            SizedBox(
              width: 30,
              child: Icon(
                Lucide.Brush,
                size: 20,
                color: cs.primary.withValues(alpha: dim),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    provider.name.trim().isEmpty
                        ? provider.baseUrl
                        : provider.name.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: AppFontWeights.medium,
                      color: cs.onSurface.withValues(alpha: 0.92 * dim),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    provider.baseUrl,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface.withValues(alpha: 0.55 * dim),
                    ),
                  ),
                ],
              ),
            ),
            VoiceServiceSmallIconButton(
              icon: Lucide.Plus,
              tooltip: l10n.novaImageModelAdd,
              onTap: onAddModel,
            ),
            if (desktop) ...[
              const SizedBox(width: 4),
              VoiceServiceSmallIconButton(
                icon: Lucide.SquarePen,
                tooltip: l10n.novaImageProviderEdit,
                onTap: onEdit,
              ),
            ],
            const SizedBox(width: 4),
            VoiceServiceSmallIconButton(
              icon: Lucide.Trash2,
              tooltip: l10n.novaImageServicesDeleteTooltip,
              destructive: true,
              onTap: onDelete,
            ),
            const SizedBox(width: 6),
            Tooltip(
              message: l10n.novaImageServicesEnabledTooltip,
              child: IosSwitch(
                value: provider.enabled,
                onChanged: onEnabled,
                semanticLabel: l10n.novaImageServicesEnabledTooltip,
              ),
            ),
          ],
        ),
      ),
    );

    final models = provider.models.isEmpty
        ? Padding(
            padding: const EdgeInsets.fromLTRB(54, 4, 16, 12),
            child: Text(
              l10n.novaImageModelsEmpty,
              style: TextStyle(
                fontSize: 12,
                color: cs.onSurface.withValues(alpha: 0.5),
              ),
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(54, 2, 16, 2),
                child: Text(
                  '${l10n.novaImageModelsCount} · ${provider.models.length}',
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ),
              for (final model in provider.models)
                _ModelRow(
                  key: ValueKey('image-gen-model-${model.id}'),
                  model: model,
                  providerEnabled: provider.enabled,
                  desktop: desktop,
                  onParams: () => onModelParams(model),
                  onEdit: () => onEditModel(model),
                  onDelete: () => onDeleteModel(model),
                  onEnabled: (v) => onModelEnabled(model, v),
                ),
              const SizedBox(height: 6),
            ],
          );

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Divider(
          height: 0.6,
          thickness: 0.6,
          indent: 54,
          endIndent: 12,
          color: cs.outlineVariant.withValues(alpha: 0.18),
        ),
        models,
      ],
    );
    return desktop ? _CardShell(desktop: true, child: content) : content;
  }
}

/// One model under a provider: what the user sees, and its own switches.
/// Tapping the row edits the model on both platforms.
class _ModelRow extends StatelessWidget {
  const _ModelRow({
    super.key,
    required this.model,
    required this.providerEnabled,
    required this.desktop,
    required this.onParams,
    required this.onEdit,
    required this.onDelete,
    required this.onEnabled,
  });

  final ImageGenModelConfig model;
  final bool providerEnabled;
  final bool desktop;
  final VoidCallback onParams;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final ValueChanged<bool> onEnabled;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final dim = providerEnabled ? 1.0 : 0.5;
    final upstream = model.model.trim();
    return VoiceServiceTactileRow(
      onTap: onEdit,
      haptics: true,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(54, 6, 8, 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    model.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: AppFontWeights.medium,
                      color: cs.onSurface.withValues(alpha: 0.9 * dim),
                    ),
                  ),
                  if (model.label != upstream) ...[
                    const SizedBox(height: 2),
                    Text(
                      upstream,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurface.withValues(alpha: 0.5 * dim),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            VoiceServiceSmallIconButton(
              icon: Lucide.SlidersHorizontal,
              tooltip: l10n.novaImageModelParams,
              onTap: onParams,
            ),
            if (desktop) ...[
              const SizedBox(width: 4),
              VoiceServiceSmallIconButton(
                icon: Lucide.SquarePen,
                tooltip: l10n.novaImageModelEdit,
                onTap: onEdit,
              ),
            ],
            const SizedBox(width: 4),
            VoiceServiceSmallIconButton(
              icon: Lucide.Trash2,
              tooltip: l10n.novaImageServicesDeleteTooltip,
              destructive: true,
              onTap: onDelete,
            ),
            const SizedBox(width: 6),
            Tooltip(
              message: l10n.novaImageServicesEnabledTooltip,
              child: IosSwitch(
                value: model.enabled,
                onChanged: onEnabled,
                semanticLabel: l10n.novaImageServicesEnabledTooltip,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final subtitle = this.subtitle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: AppFontWeights.medium,
                    color: cs.onSurface.withValues(alpha: 0.92),
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          IosSwitch(value: value, onChanged: onChanged, semanticLabel: title),
        ],
      ),
    );
  }
}

/// Opens the add / edit form of a provider: a dialog on desktop, a page on
/// phones. Returns the saved provider, or null when cancelled. [existing] is
/// the current list, used to refuse a name another provider already has.
Future<ImageGenProviderConfig?> showImageGenProviderEditor(
  BuildContext context, {
  required bool desktop,
  required List<ImageGenProviderConfig> existing,
  ImageGenProviderConfig? initial,
}) {
  final l10n = AppLocalizations.of(context)!;
  final editorKey = GlobalKey<_ProviderEditorState>();
  return _showEditor<ImageGenProviderConfig>(
    context,
    desktop: desktop,
    title: initial == null
        ? l10n.novaImageProviderAdd
        : l10n.novaImageProviderEdit,
    submit: () => editorKey.currentState?.submit(),
    build: (onSaved) => _ProviderEditor(
      key: editorKey,
      initial: initial,
      existing: existing,
      desktop: desktop,
      onSaved: onSaved,
    ),
  );
}

/// Opens the add / edit form of a model under one provider.
Future<ImageGenModelConfig?> showImageGenModelEditor(
  BuildContext context, {
  required bool desktop,
  required List<ImageGenModelConfig> existing,
  ImageGenModelConfig? initial,
}) {
  final l10n = AppLocalizations.of(context)!;
  final editorKey = GlobalKey<_ModelEditorState>();
  return _showEditor<ImageGenModelConfig>(
    context,
    desktop: desktop,
    title: initial == null ? l10n.novaImageModelAdd : l10n.novaImageModelEdit,
    submit: () => editorKey.currentState?.submit(),
    build: (onSaved) => _ModelEditor(
      key: editorKey,
      initial: initial,
      existing: existing,
      desktop: desktop,
      onSaved: onSaved,
    ),
  );
}

/// Shows an editor as a 520×680 dialog on desktop, or as a pushed page on
/// phones; [submit] validates and saves the form.
Future<T?> _showEditor<T>(
  BuildContext context, {
  required bool desktop,
  required String title,
  required VoidCallback submit,
  required Widget Function(void Function(T) onSaved) build,
}) {
  final l10n = AppLocalizations.of(context)!;

  if (desktop) {
    return showDialog<T>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        backgroundColor: ctx.overlaySurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 680),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: AppFontWeights.semibold,
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: SingleChildScrollView(
                    child: build((s) => Navigator.of(ctx).pop(s)),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text(l10n.novaImageServicesCancelAction),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: submit,
                      child: Text(l10n.novaImageServicesSaveAction),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  return Navigator.of(context).push<T>(
    MaterialPageRoute(
      builder: (ctx) => Scaffold(
        backgroundColor: Theme.of(ctx).colorScheme.surface,
        appBar: AppBar(
          leading: VoiceServicePageIconButton(
            icon: Lucide.ArrowLeft,
            tooltip: l10n.novaImageServicesCancelAction,
            onTap: () => Navigator.of(ctx).pop(),
          ),
          title: Text(title),
          actions: [
            VoiceServicePageIconButton(
              icon: Lucide.Check,
              tooltip: l10n.novaImageServicesSaveAction,
              onTap: submit,
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              VoiceServiceMobileCard(
                children: [build((s) => Navigator.of(ctx).pop(s))],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ProviderEditor extends StatefulWidget {
  const _ProviderEditor({
    super.key,
    required this.initial,
    required this.existing,
    required this.desktop,
    required this.onSaved,
  });

  final ImageGenProviderConfig? initial;
  final List<ImageGenProviderConfig> existing;
  final bool desktop;
  final void Function(ImageGenProviderConfig) onSaved;

  @override
  State<_ProviderEditor> createState() => _ProviderEditorState();
}

class _ProviderEditorState extends State<_ProviderEditor> {
  late final _name = TextEditingController(text: widget.initial?.name);
  late final _url = TextEditingController(text: widget.initial?.baseUrl);
  late final _apiKey = TextEditingController(text: widget.initial?.apiKey);
  late ImageGenProtocol _protocol =
      widget.initial?.protocol ?? ImageGenProtocol.auto;
  late bool _enabled = widget.initial?.enabled ?? true;
  Map<String, String> _errors = const {};

  @override
  void dispose() {
    for (final c in [_name, _url, _apiKey]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Field errors of the current input; empty when it can be saved.
  Map<String, String> _validate(AppLocalizations l10n) {
    final errors = <String, String>{};
    final name = _name.text.trim();
    if (name.isEmpty) errors['name'] = l10n.novaImageServicesErrorRequired;
    if (_url.text.trim().isEmpty) {
      errors['url'] = l10n.novaImageServicesErrorRequired;
    } else if (!isValidEndpointUrl(_url.text)) {
      errors['url'] = l10n.novaImageServicesErrorUrl;
    }
    final clash = widget.existing.any(
      (p) =>
          p.id != widget.initial?.id &&
          p.name.trim().toLowerCase() == name.toLowerCase(),
    );
    if (!errors.containsKey('name') && clash) {
      errors['name'] = l10n.novaImageServicesErrorDuplicate;
    }
    return errors;
  }

  void submit() {
    final errors = _validate(AppLocalizations.of(context)!);
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return;
    final initial = widget.initial;
    widget.onSaved(
      ImageGenProviderConfig(
        id: initial?.id ?? const Uuid().v4(),
        name: _name.text.trim(),
        baseUrl: _url.text.trim(),
        apiKey: _apiKey.text.trim(),
        enabled: _enabled,
        protocol: _protocol,
        models: initial?.models ?? const <ImageGenModelConfig>[],
      ),
    );
  }

  static String _protocolLabel(AppLocalizations l10n, ImageGenProtocol p) =>
      switch (p) {
        ImageGenProtocol.auto => l10n.novaImageProtocolAuto,
        ImageGenProtocol.openai => l10n.novaImageProtocolOpenAI,
        ImageGenProtocol.openRouter => l10n.novaImageProtocolOpenRouter,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final desktop = widget.desktop;
    void pick(ImageGenProtocol p) => setState(() => _protocol = p);
    final protocolRow = desktop
        ? VoiceServiceSelectRow<ImageGenProtocol>(
            label: l10n.novaImageFieldProtocol,
            value: _protocol,
            options: ImageGenProtocol.values,
            labelFor: (p) => _protocolLabel(l10n, p),
            onSelected: pick,
          )
        : VoiceServiceMobileSelectRow<ImageGenProtocol>(
            label: l10n.novaImageFieldProtocol,
            value: _protocol,
            options: ImageGenProtocol.values,
            labelFor: (p) => _protocolLabel(l10n, p),
            onSelected: pick,
          );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Field(
          label: l10n.novaImageServicesFieldName,
          controller: _name,
          hint: l10n.novaImageServicesFieldNameHint,
          errorText: _errors['name'],
          desktop: desktop,
        ),
        _Field(
          label: l10n.novaImageServicesFieldUrl,
          controller: _url,
          hint: 'https://openrouter.ai/api/v1/images',
          help: l10n.novaImageServicesFieldUrlHelp,
          keyboard: TextInputType.url,
          errorText: _errors['url'],
          desktop: desktop,
        ),
        _Field(
          label: l10n.novaImageServicesFieldApiKey,
          controller: _apiKey,
          hint: 'sk-…',
          help: l10n.novaImageServicesFieldApiKeyHelp,
          obscure: true,
          desktop: desktop,
        ),
        protocolRow,
        _SwitchRow(
          title: l10n.novaImageServicesEnabledTooltip,
          value: _enabled,
          onChanged: (v) => setState(() => _enabled = v),
        ),
      ],
    );
  }
}

class _ModelEditor extends StatefulWidget {
  const _ModelEditor({
    super.key,
    required this.initial,
    required this.existing,
    required this.desktop,
    required this.onSaved,
  });

  final ImageGenModelConfig? initial;
  final List<ImageGenModelConfig> existing;
  final bool desktop;
  final void Function(ImageGenModelConfig) onSaved;

  @override
  State<_ModelEditor> createState() => _ModelEditorState();
}

class _ModelEditorState extends State<_ModelEditor> {
  late final _model = TextEditingController(text: widget.initial?.model);
  late final _displayName = TextEditingController(
    text: widget.initial?.displayName,
  );
  late bool _enabled = widget.initial?.enabled ?? true;
  Map<String, String> _errors = const {};

  @override
  void dispose() {
    for (final c in [_model, _displayName]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Field errors of the current input; empty when it can be saved.
  Map<String, String> _validate(AppLocalizations l10n) {
    final errors = <String, String>{};
    final model = _model.text.trim();
    if (model.isEmpty) errors['model'] = l10n.novaImageServicesErrorRequired;
    final clash = widget.existing.any(
      (m) =>
          m.id != widget.initial?.id &&
          m.model.trim().toLowerCase() == model.toLowerCase(),
    );
    if (!errors.containsKey('model') && clash) {
      errors['model'] = l10n.novaImageServicesErrorDuplicate;
    }
    return errors;
  }

  void submit() {
    final errors = _validate(AppLocalizations.of(context)!);
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return;
    final initial = widget.initial;
    final name = _displayName.text.trim();
    // Keep the parameters the model already carries; editing its name or
    // switch must not drop them.
    widget.onSaved(
      ImageGenModelConfig(
        id: initial?.id ?? const Uuid().v4(),
        model: _model.text.trim(),
        displayName: name.isEmpty ? null : name,
        enabled: _enabled,
        params: initial?.params ?? const {},
        customParams: initial?.customParams ?? const [],
        resolutionPresets: initial?.resolutionPresets ?? const [],
        body: initial?.body ?? const [],
        sizeFormat: initial?.sizeFormat,
        paramsOwned: initial?.paramsOwned ?? false,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final desktop = widget.desktop;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Field(
          label: l10n.novaImageServicesFieldModel,
          controller: _model,
          hint: l10n.novaImageServicesFieldModelHint,
          errorText: _errors['model'],
          desktop: desktop,
        ),
        _Field(
          label: l10n.novaImageFieldDisplayName,
          controller: _displayName,
          desktop: desktop,
        ),
        _SwitchRow(
          title: l10n.novaImageServicesEnabledTooltip,
          value: _enabled,
          onChanged: (v) => setState(() => _enabled = v),
        ),
      ],
    );
  }
}

class _Field extends StatefulWidget {
  const _Field({
    required this.label,
    required this.controller,
    required this.desktop,
    this.hint,
    this.help,
    this.errorText,
    this.obscure = false,
    this.keyboard,
  });

  final String label;
  final TextEditingController controller;
  final bool desktop;
  final String? hint;
  final String? help;
  final String? errorText;
  final bool obscure;
  final TextInputType? keyboard;

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final desktop = widget.desktop;
    final radius = BorderRadius.circular(desktop ? 10 : 12);
    OutlineInputBorder border([Color? color]) => OutlineInputBorder(
      borderRadius: radius,
      borderSide: color == null
          ? (desktop ? const BorderSide() : BorderSide.none)
          : BorderSide(color: color),
    );
    return Padding(
      padding: desktop
          ? const EdgeInsets.symmetric(horizontal: 4, vertical: 6)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.label,
            style: TextStyle(
              fontSize: desktop ? 12 : 13,
              fontWeight: desktop
                  ? AppFontWeights.regular
                  : AppFontWeights.semibold,
              color: cs.onSurface.withValues(alpha: 0.72),
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: widget.controller,
            obscureText: widget.obscure && _hidden,
            autocorrect: false,
            enableSuggestions: !widget.obscure,
            keyboardType: widget.keyboard,
            decoration: InputDecoration(
              hintText: widget.hint,
              errorText: widget.errorText,
              helperText: widget.help,
              helperMaxLines: 3,
              isDense: true,
              filled: !desktop,
              fillColor: desktop ? null : context.appColors.surfaceFill,
              border: border(),
              enabledBorder: desktop ? null : border(),
              focusedBorder: desktop ? null : border(cs.primary),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 12,
              ),
              suffixIcon: widget.obscure
                  ? IconButton(
                      icon: Icon(
                        _hidden ? Lucide.Eye : Lucide.EyeOff,
                        size: 18,
                      ),
                      onPressed: () => setState(() => _hidden = !_hidden),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
