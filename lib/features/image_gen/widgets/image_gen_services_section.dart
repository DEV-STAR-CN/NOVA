// Nova: Settings → Image services. The list of image models the agent's
// image_generate tool may use, and whether it must ask before generating.
//
// Shared by the mobile page (image_gen_services_page.dart) and the desktop
// pane (desktop/setting/image_gen_services_pane.dart); built from the voice
// services' widgets so it looks like its neighbours.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/providers/settings_provider.dart';
import '../../../core/services/image_gen/image_gen_service_config.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_switch.dart';
import '../../../theme/app_font_weights.dart';
import '../../../theme/app_semantic_colors.dart';
import '../../provider/widgets/provider_endpoints.dart' show isValidEndpointUrl;
import '../../settings/widgets/custom_theme_widgets.dart'
    show showCustomThemeConfirmDialog;
import '../../settings/widgets/voice_service_widgets.dart';

class ImageGenServicesSection extends StatelessWidget {
  const ImageGenServicesSection({super.key, this.desktop = false});

  final bool desktop;

  Future<void> _add(BuildContext context) async {
    final settings = context.read<SettingsProvider>();
    final created = await showImageGenServiceEditor(
      context,
      desktop: desktop,
      existing: settings.imageGenServices,
    );
    if (created == null) return;
    await settings.setImageGenServices([...settings.imageGenServices, created]);
  }

  Future<void> _edit(
    BuildContext context,
    ImageGenServiceConfig service,
  ) async {
    final settings = context.read<SettingsProvider>();
    final edited = await showImageGenServiceEditor(
      context,
      desktop: desktop,
      existing: settings.imageGenServices,
      initial: service,
    );
    if (edited == null) return;
    await _replace(settings, edited);
  }

  Future<void> _replace(
    SettingsProvider settings,
    ImageGenServiceConfig service,
  ) => settings.setImageGenServices([
    for (final s in settings.imageGenServices) s.id == service.id ? service : s,
  ]);

  Future<void> _delete(
    BuildContext context,
    ImageGenServiceConfig service,
  ) async {
    final settings = context.read<SettingsProvider>();
    final ok = await showCustomThemeConfirmDialog(
      context,
      message: AppLocalizations.of(context)!.novaImageServicesDeleteConfirm,
    );
    if (!ok) return;
    await settings.setImageGenServices([
      for (final s in settings.imageGenServices)
        if (s.id != service.id) s,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settings = context.watch<SettingsProvider>();
    final services = settings.imageGenServices;

    Widget card(ImageGenServiceConfig s) => _ServiceCard(
      key: ValueKey('image-gen-service-${s.id}'),
      service: s,
      desktop: desktop,
      onEdit: () => _edit(context, s),
      onDelete: () => _delete(context, s),
      onEnabled: (v) => _replace(settings, s.copyWith(enabled: v)),
    );

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: VoiceServiceSectionHeader(
            title: l10n.novaImageServicesTitle,
            addTooltip: l10n.novaImageServicesAddTooltip,
            onAdd: () => _add(context),
            desktop: desktop,
            first: true,
          ),
        ),
        if (desktop) const SliverToBoxAdapter(child: SizedBox(height: 12)),
        SliverToBoxAdapter(
          child: services.isEmpty
              ? _EmptyState(desktop: desktop)
              : desktop
              ? Column(
                  children: [
                    for (final s in services)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: card(s),
                      ),
                  ],
                )
              : VoiceServiceMobileCard(
                  children: [
                    for (var i = 0; i < services.length; i++) ...[
                      if (i > 0) voiceServiceMobileDivider(context),
                      card(services[i]),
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

class _ServiceCard extends StatelessWidget {
  const _ServiceCard({
    super.key,
    required this.service,
    required this.desktop,
    required this.onEdit,
    required this.onDelete,
    required this.onEnabled,
  });

  final ImageGenServiceConfig service;
  final bool desktop;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final ValueChanged<bool> onEnabled;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final dim = service.enabled ? 1.0 : 0.5;
    final row = VoiceServiceTactileRow(
      onTap: onEdit,
      haptics: true,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Row(
          children: [
            SizedBox(
              width: 30,
              child: Icon(
                Lucide.Image,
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
                    service.name.trim().isEmpty
                        ? service.model
                        : service.name.trim(),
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
                    service.fullModelName,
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
            if (desktop) ...[
              VoiceServiceSmallIconButton(
                icon: Lucide.SquarePen,
                tooltip: l10n.novaImageServicesEditTooltip,
                onTap: onEdit,
              ),
              const SizedBox(width: 4),
            ],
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
                value: service.enabled,
                onChanged: onEnabled,
                semanticLabel: l10n.novaImageServicesEnabledTooltip,
              ),
            ),
          ],
        ),
      ),
    );
    return desktop ? _CardShell(desktop: true, child: row) : row;
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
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
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurface.withValues(alpha: 0.55),
                  ),
                ),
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

/// Opens the add / edit form: a dialog on desktop, a page on phones.
/// Returns the saved entry, or null when cancelled. [existing] is the current
/// list, used to refuse a name another entry already has.
Future<ImageGenServiceConfig?> showImageGenServiceEditor(
  BuildContext context, {
  required bool desktop,
  required List<ImageGenServiceConfig> existing,
  ImageGenServiceConfig? initial,
}) {
  final l10n = AppLocalizations.of(context)!;
  final title = initial == null
      ? l10n.novaImageServicesAddTitle
      : l10n.novaImageServicesEditTitle;
  final editorKey = GlobalKey<_EditorState>();
  Widget editor(void Function(ImageGenServiceConfig) onSaved) => _Editor(
    key: editorKey,
    initial: initial,
    existing: existing,
    desktop: desktop,
    onSaved: onSaved,
  );

  if (desktop) {
    return showDialog<ImageGenServiceConfig>(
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
                    child: editor((s) => Navigator.of(ctx).pop(s)),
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
                      onPressed: () => editorKey.currentState?.submit(),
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

  return Navigator.of(context).push<ImageGenServiceConfig>(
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
              onTap: () => editorKey.currentState?.submit(),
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
                children: [editor((s) => Navigator.of(ctx).pop(s))],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Editor extends StatefulWidget {
  const _Editor({
    super.key,
    required this.initial,
    required this.existing,
    required this.desktop,
    required this.onSaved,
  });

  final ImageGenServiceConfig? initial;
  final List<ImageGenServiceConfig> existing;
  final bool desktop;
  final void Function(ImageGenServiceConfig) onSaved;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final _name = TextEditingController(text: widget.initial?.name);
  late final _provider = TextEditingController(
    text: widget.initial?.providerName,
  );
  late final _url = TextEditingController(text: widget.initial?.url);
  late final _model = TextEditingController(text: widget.initial?.model);
  late final _apiKey = TextEditingController(text: widget.initial?.apiKey);
  Map<String, String> _errors = const {};

  @override
  void dispose() {
    for (final c in [_name, _provider, _url, _model, _apiKey]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Field errors of the current input; empty when it can be saved.
  Map<String, String> _validate(AppLocalizations l10n) {
    final errors = <String, String>{};
    final name = _name.text.trim();
    for (final (key, c) in [
      ('name', _name),
      ('provider', _provider),
      ('url', _url),
      ('model', _model),
    ]) {
      if (c.text.trim().isEmpty) {
        errors[key] = l10n.novaImageServicesErrorRequired;
      }
    }
    if (!errors.containsKey('url') && !isValidEndpointUrl(_url.text)) {
      errors['url'] = l10n.novaImageServicesErrorUrl;
    }
    final clash = widget.existing.any(
      (s) =>
          s.id != widget.initial?.id &&
          s.name.trim().toLowerCase() == name.toLowerCase(),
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
    final base =
        widget.initial ??
        ImageGenServiceConfig(
          id: const Uuid().v4(),
          name: '',
          providerName: '',
          url: '',
          model: '',
        );
    widget.onSaved(
      base.copyWith(
        name: _name.text.trim(),
        providerName: _provider.text.trim(),
        url: _url.text.trim(),
        model: _model.text.trim(),
        apiKey: _apiKey.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    Widget field(
      String key,
      String label,
      TextEditingController c, {
      String? hint,
      String? help,
      bool obscure = false,
      TextInputType? keyboard,
    }) => _Field(
      label: label,
      controller: c,
      hint: hint,
      help: help,
      obscure: obscure,
      keyboard: keyboard,
      errorText: _errors[key],
      desktop: widget.desktop,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field(
          'name',
          l10n.novaImageServicesFieldName,
          _name,
          hint: l10n.novaImageServicesFieldNameHint,
        ),
        field(
          'provider',
          l10n.novaImageServicesFieldProvider,
          _provider,
          hint: l10n.novaImageServicesFieldProviderHint,
        ),
        field(
          'url',
          l10n.novaImageServicesFieldUrl,
          _url,
          hint: 'https://openrouter.ai/api/v1/images',
          help: l10n.novaImageServicesFieldUrlHelp,
          keyboard: TextInputType.url,
        ),
        field(
          'model',
          l10n.novaImageServicesFieldModel,
          _model,
          hint: l10n.novaImageServicesFieldModelHint,
        ),
        field(
          'apiKey',
          l10n.novaImageServicesFieldApiKey,
          _apiKey,
          hint: 'sk-…',
          help: l10n.novaImageServicesFieldApiKeyHelp,
          obscure: true,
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
