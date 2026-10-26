// Nova: UI for a provider's extra base URLs, shared by the mobile provider
// page and the desktop providers pane.
//
// - [BaseUrlFieldSuffix] sits inside the Base URL field: latency of the main
//   address (tap to test again) and a "+" to add an address.
// - [ProviderEndpointList] lists the extra addresses under the field.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/models/provider_endpoint.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/services/endpoint_latency_service.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_switch.dart';
import '../../../shared/widgets/ios_tile_button.dart';
import '../../../theme/app_font_weights.dart';
import '../../settings/widgets/custom_theme_widgets.dart' show showAppDialog;

/// Inside the Base URL field: main address latency and the "+" button.
class BaseUrlFieldSuffix extends StatelessWidget {
  const BaseUrlFieldSuffix({super.key, required this.providerKey});

  final String providerKey;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final cfg = context.watch<SettingsProvider>().getProviderConfig(
      providerKey,
    );
    final full = cfg.extraEndpoints.length >= ProviderEndpoint.maxPerProvider;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        LatencyChip(providerKey: providerKey, url: cfg.baseUrl),
        Tooltip(
          message: full
              ? l10n.novaEndpointLimitReached
              : l10n.novaEndpointAddTooltip,
          child: IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Lucide.Plus,
              size: 18,
              color: full
                  ? cs.onSurface.withValues(alpha: 0.3)
                  : cs.onSurface.withValues(alpha: 0.75),
            ),
            onPressed: full
                ? null
                : () => showProviderEndpointDialog(context, providerKey),
          ),
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}

/// Latency of [url]; tapping tests every address of the provider again.
class LatencyChip extends StatelessWidget {
  const LatencyChip({super.key, required this.providerKey, required this.url});

  final String providerKey;
  final String url;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final service = EndpointLatencyService.instance;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final result = service.latencyOf(providerKey, url);
        final probing = service.isProbing(providerKey);
        final (text, color) = switch (result) {
          null => (
            l10n.novaEndpointLatencyTest,
            cs.onSurface.withValues(alpha: 0.5),
          ),
          EndpointLatency(ms: null) => (
            l10n.novaEndpointLatencyTimeout,
            cs.error,
          ),
          EndpointLatency(:final ms?) => (
            '$ms ms',
            ms < 300
                ? Colors.green.shade600
                : ms < 1000
                ? Colors.orange.shade700
                : cs.error,
          ),
        };
        return Tooltip(
          message: l10n.novaEndpointLatencyTooltip,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: probing
                ? null
                : () => service.refresh(
                    context.read<SettingsProvider>().getProviderConfig(
                      providerKey,
                    ),
                  ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: probing && result == null
                  ? const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 1.6),
                    )
                  : Text(
                      text,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: AppFontWeights.medium,
                        color: color,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// The extra addresses, under the Base URL field. Empty when there are none.
class ProviderEndpointList extends StatelessWidget {
  const ProviderEndpointList({super.key, required this.providerKey});

  final String providerKey;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final cfg = context.watch<SettingsProvider>().getProviderConfig(
      providerKey,
    );
    if (cfg.extraEndpoints.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        children: [
          for (final e in cfg.extraEndpoints)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () =>
                  showProviderEndpointDialog(context, providerKey, existing: e),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    Icon(
                      e.isImage ? Lucide.Image : Lucide.Link,
                      size: 15,
                      color: cs.onSurface.withValues(alpha: 0.55),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      endpointDisplayName(e, l10n),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: AppFontWeights.medium,
                        color: cs.onSurface.withValues(alpha: 0.85),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        e.isImage ? e.imageUrl : e.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurface.withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                    if (e.isImage)
                      Text(
                        l10n.novaEndpointImageBadge,
                        style: TextStyle(fontSize: 12, color: cs.primary),
                      )
                    else
                      LatencyChip(providerKey: providerKey, url: e.url),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

String endpointDisplayName(ProviderEndpoint e, AppLocalizations l10n) =>
    (e.name ?? '').trim().isEmpty
    ? l10n.novaEndpointBackupName
    : e.name!.trim();

/// True when [url] can be used as a base URL (http or https with a host).
bool isValidEndpointUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

/// Adds an address to [providerKey], or edits / deletes [existing].
Future<void> showProviderEndpointDialog(
  BuildContext context,
  String providerKey, {
  ProviderEndpoint? existing,
}) async {
  final settings = context.read<SettingsProvider>();
  final result = await showAppDialog<_EndpointDialogResult>(
    context,
    maxWidth: 440,
    child: _EndpointForm(
      existing: existing,
      isOpenRouter: isOpenRouterConfig(settings.getProviderConfig(providerKey)),
    ),
  );
  if (result == null) return;
  final cfg = settings.getProviderConfig(providerKey);
  final list = [...cfg.extraEndpoints];
  final index = existing == null
      ? -1
      : list.indexWhere((e) => e.id == existing.id);
  if (result.delete) {
    if (index >= 0) list.removeAt(index);
  } else if (index >= 0) {
    list[index] = result.endpoint!;
  } else {
    if (list.length >= ProviderEndpoint.maxPerProvider) return;
    list.add(result.endpoint!);
  }
  await settings.setProviderConfig(
    providerKey,
    cfg.copyWith(extraEndpoints: list),
  );
}

class _EndpointDialogResult {
  const _EndpointDialogResult.save(this.endpoint) : delete = false;
  const _EndpointDialogResult.delete() : endpoint = null, delete = true;

  final ProviderEndpoint? endpoint;
  final bool delete;
}

class _EndpointForm extends StatefulWidget {
  const _EndpointForm({required this.existing, required this.isOpenRouter});

  final ProviderEndpoint? existing;
  final bool isOpenRouter;

  @override
  State<_EndpointForm> createState() => _EndpointFormState();
}

class _EndpointFormState extends State<_EndpointForm> {
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final TextEditingController _url = TextEditingController(
    text: widget.existing?.url ?? '',
  );
  late final TextEditingController _path = TextEditingController(
    text: widget.existing?.imagePath ?? '',
  );
  late bool _isImage = widget.existing?.isImage ?? false;
  bool _showUrlError = false;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _path.dispose();
    super.dispose();
  }

  void _save() {
    if (!isValidEndpointUrl(_url.text)) {
      setState(() => _showUrlError = true);
      return;
    }
    final name = _name.text.trim();
    final path = _path.text.trim();
    Navigator.of(context).pop(
      _EndpointDialogResult.save(
        ProviderEndpoint(
          id:
              widget.existing?.id ??
              DateTime.now().microsecondsSinceEpoch.toRadixString(36),
          name: name.isEmpty ? null : name,
          url: _url.text.trim(),
          isImage: _isImage,
          imagePath: _isImage && path.isNotEmpty ? path : null,
        ),
      ),
    );
  }

  InputDecoration _decoration(
    BuildContext context, {
    String? hint,
    String? error,
  }) {
    final cs = Theme.of(context).colorScheme;
    OutlineInputBorder border(Color c) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: c, width: 0.8),
    );
    return InputDecoration(
      isDense: true,
      hintText: hint,
      errorText: error,
      errorMaxLines: 2,
      filled: true,
      fillColor: cs.onSurface.withValues(alpha: 0.04),
      border: border(cs.outlineVariant.withValues(alpha: 0.3)),
      enabledBorder: border(cs.outlineVariant.withValues(alpha: 0.3)),
      focusedBorder: border(cs.primary.withValues(alpha: 0.5)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(left: 2, bottom: 6, top: 12),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.8),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.existing == null
                ? l10n.novaEndpointAddTitle
                : l10n.novaEndpointEditTitle,
            style: TextStyle(
              fontSize: 16,
              fontWeight: AppFontWeights.semibold,
              color: cs.onSurface,
            ),
          ),
          _label(context, l10n.novaEndpointNameLabel),
          TextField(
            controller: _name,
            decoration: _decoration(context, hint: l10n.novaEndpointNameHint),
          ),
          _label(context, l10n.novaEndpointUrlLabel),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            onChanged: (_) {
              if (_showUrlError) setState(() => _showUrlError = false);
            },
            decoration: _decoration(
              context,
              hint: 'https://example.com/v1',
              error: _showUrlError ? l10n.novaEndpointUrlInvalid : null,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.novaEndpointImageLabel,
                      style: TextStyle(fontSize: 14, color: cs.onSurface),
                    ),
                    Text(
                      l10n.novaEndpointImageSubtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              ),
              IosSwitch(
                value: _isImage,
                onChanged: (v) => setState(() => _isImage = v),
              ),
            ],
          ),
          if (_isImage) ...[
            _label(context, l10n.novaEndpointImagePathLabel),
            TextField(
              controller: _path,
              decoration: _decoration(
                context,
                hint: ProviderEndpoint.defaultImagePath,
              ),
            ),
          ],
          if (widget.isOpenRouter) ...[
            const SizedBox(height: 10),
            Text(
              l10n.novaEndpointOpenRouterNote,
              style: TextStyle(
                fontSize: 12,
                color: cs.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              if (widget.existing != null) ...[
                Expanded(
                  child: IosTileButton(
                    icon: Lucide.Trash2,
                    label: l10n.novaEndpointDelete,
                    foregroundColor: cs.error,
                    onTap: () => Navigator.of(
                      context,
                    ).pop(const _EndpointDialogResult.delete()),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: IosTileButton(
                  icon: Lucide.X,
                  label: l10n.novaEndpointCancel,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: IosTileButton(
                  icon: Lucide.Check,
                  label: l10n.novaEndpointSave,
                  backgroundColor: cs.primary,
                  onTap: _save,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
