// Nova: first-token timeout settings, shown on the auto-retry page (mobile)
// and pane (desktop). The values live in AutoRetryOptions; the retry logic is
// withKeyFallback in multi_key_dispatch.dart.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/models/auto_retry_options.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_switch.dart';
import '../../../shared/widgets/section_card.dart';
import '../../../theme/app_font_weights.dart';
import '../../../theme/app_semantic_colors.dart';

class FirstOutputTimeoutSection extends StatefulWidget {
  const FirstOutputTimeoutSection({super.key});

  @override
  State<FirstOutputTimeoutSection> createState() =>
      _FirstOutputTimeoutSectionState();
}

class _FirstOutputTimeoutSectionState extends State<FirstOutputTimeoutSection> {
  // Set up front: the fields are only built while the switch is on, and
  // lazy creation in dispose() would look up providers on a dead element.
  late final SettingsProvider _settings;
  late final TextEditingController _timeoutCtl;
  late final TextEditingController _maxWaitCtl;
  final FocusNode _timeoutFn = FocusNode();
  final FocusNode _maxWaitFn = FocusNode();

  @override
  void initState() {
    super.initState();
    _settings = context.read<SettingsProvider>();
    final o = _settings.autoRetryOptions;
    _timeoutCtl = TextEditingController(text: '${o.firstOutputTimeoutSec}');
    _maxWaitCtl = TextEditingController(text: '${o.firstOutputMaxWaitSec}');
    // Typing already saved the value; leaving a field only shows it as
    // saved (clamped). Saving here could run while the page is closing.
    _timeoutFn.addListener(() {
      if (!_timeoutFn.hasFocus) _showSaved();
    });
    _maxWaitFn.addListener(() {
      if (!_maxWaitFn.hasFocus) _showSaved();
    });
  }

  @override
  void dispose() {
    _timeoutFn.dispose();
    _maxWaitFn.dispose();
    _timeoutCtl.dispose();
    _maxWaitCtl.dispose();
    super.dispose();
  }

  /// Saves the typed numbers (clamped by [AutoRetryOptions]). Every change is
  /// saved at once, so the page's own save when it closes sees them too.
  void _commit({bool syncFields = true}) {
    final o = _settings.autoRetryOptions;
    _settings.setAutoRetryOptions(
      o.copyWith(
        firstOutputTimeoutSec:
            int.tryParse(_timeoutCtl.text.trim()) ?? o.firstOutputTimeoutSec,
        firstOutputMaxWaitSec:
            int.tryParse(_maxWaitCtl.text.trim()) ?? o.firstOutputMaxWaitSec,
      ),
    );
    if (syncFields) _showSaved();
  }

  void _showSaved() {
    final o = _settings.autoRetryOptions;
    _timeoutCtl.text = '${o.firstOutputTimeoutSec}';
    _maxWaitCtl.text = '${o.firstOutputMaxWaitSec}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final options = context.watch<SettingsProvider>().autoRetryOptions;
    Widget divider() => Container(height: 1, color: context.appColors.hairline);
    return SectionCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.novaFirstOutputTimeoutTitle,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: AppFontWeights.semibold,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        l10n.novaFirstOutputTimeoutSubtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurface.withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              IosSwitch(
                value: options.firstOutputTimeoutEnabled,
                onChanged: (v) => _settings.setAutoRetryOptions(
                  options.copyWith(firstOutputTimeoutEnabled: v),
                ),
              ),
            ],
          ),
        ),
        if (options.firstOutputTimeoutEnabled) ...[
          divider(),
          _numberRow(
            context,
            label: l10n.novaFirstOutputTimeoutSeconds,
            controller: _timeoutCtl,
            focusNode: _timeoutFn,
          ),
          divider(),
          _numberRow(
            context,
            label: l10n.novaFirstOutputMaxWaitSeconds,
            controller: _maxWaitCtl,
            focusNode: _maxWaitFn,
          ),
        ],
      ],
    );
  }

  Widget _numberRow(
    BuildContext context, {
    required String label,
    required TextEditingController controller,
    required FocusNode focusNode,
  }) {
    final cs = Theme.of(context).colorScheme;
    OutlineInputBorder border(Color c, [double w = 0.6]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: c, width: w),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: cs.onSurface.withValues(alpha: 0.88),
              ),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 110,
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              textAlign: TextAlign.end,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: context.appColors.surfaceCardFill,
                border: border(cs.outlineVariant.withValues(alpha: 0.12)),
                enabledBorder: border(
                  cs.outlineVariant.withValues(alpha: 0.12),
                ),
                focusedBorder: border(cs.primary.withValues(alpha: 0.45), 1),
              ),
              onChanged: (_) => _commit(syncFields: false),
              onEditingComplete: _commit,
              onSubmitted: (_) => _commit(),
            ),
          ),
        ],
      ),
    );
  }
}
