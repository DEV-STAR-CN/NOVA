// Nova: full-screen welcome shown on first launch (and replayable from
// Settings → Guides). Asks whether the user is new; the "new" path ends on a
// short "you're all set" page until the full tutorial is written.
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../../../desktop/window_title_bar.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_tile_button.dart';
import '../../../theme/app_font_weights.dart';
import '../services/nova_prefs.dart';

/// Shows the welcome screen above everything; resolves when it closes.
Future<void> showNovaWelcome(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 360),
      pageBuilder: (_, _, _) => const NovaWelcomePage(),
      transitionsBuilder: (_, anim, _, child) =>
          FadeTransition(opacity: anim, child: child),
    ),
  );
}

/// Wraps the home screen and opens the welcome once, on first launch.
class NovaWelcomeGate extends StatefulWidget {
  const NovaWelcomeGate({super.key, required this.child});

  final Widget child;

  @override
  State<NovaWelcomeGate> createState() => _NovaWelcomeGateState();
}

class _NovaWelcomeGateState extends State<NovaWelcomeGate> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || NovaPrefs.instance.welcomeSeen) return;
      await showNovaWelcome(context);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class NovaWelcomePage extends StatefulWidget {
  const NovaWelcomePage({super.key});

  @override
  State<NovaWelcomePage> createState() => _NovaWelcomePageState();
}

class _NovaWelcomePageState extends State<NovaWelcomePage>
    with TickerProviderStateMixin {
  // Intro timeline: logo, then the question, then the two answers rising
  // slowly one after the other.
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3000),
  );
  // Slow, endless drift of the background glow.
  late final AnimationController _glow = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 9),
  );
  bool _done = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    if (reduceMotion) {
      _intro.value = 1;
      _glow.stop();
    } else if (!_intro.isAnimating && _intro.value == 0) {
      _intro.forward();
      _glow.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _intro.dispose();
    _glow.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    await NovaPrefs.instance.setWelcomeSeen(true);
    if (mounted) Navigator.of(context).pop();
  }

  Animation<double> _interval(double begin, double end) => CurvedAnimation(
    parent: _intro,
    curve: Interval(begin, end, curve: Curves.easeOutCubic),
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isWindows = defaultTargetPlatform == TargetPlatform.windows;
    final content = AnimatedSwitcher(
      duration: const Duration(milliseconds: 520),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween(begin: 0.97, end: 1.0).animate(anim),
          child: child,
        ),
      ),
      child: _done
          ? _DoneView(key: const ValueKey('done'), onStart: _close)
          : _QuestionView(
              key: const ValueKey('question'),
              logo: _interval(0.0, 0.3),
              question: _interval(0.12, 0.42),
              newbie: _interval(0.42, 0.75),
              veteran: _interval(0.55, 0.9),
              onNewbie: () => setState(() => _done = true),
              onVeteran: _close,
            ),
    );
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: cs.surface,
        body: Stack(
          children: [
            Positioned.fill(child: _GlowBackground(animation: _glow)),
            Column(
              children: [
                if (isWindows) const WindowTitleBar(),
                Expanded(
                  child: SafeArea(
                    top: !isWindows,
                    child: Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 32,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 560),
                          child: content,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _GlowBackground extends StatelessWidget {
  const _GlowBackground({required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final t = Curves.easeInOut.transform(animation.value);
        Widget orb(Alignment at, Color color, double size) => Align(
          alignment: at,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  color.withValues(alpha: dark ? 0.22 : 0.16),
                  color.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        );
        return Stack(
          children: [
            orb(Alignment(-0.9 + 0.3 * t, -0.8 + 0.2 * t), cs.primary, 520),
            orb(Alignment(0.95 - 0.25 * t, 0.7 - 0.3 * t), cs.tertiary, 460),
          ],
        );
      },
    );
  }
}

class _QuestionView extends StatelessWidget {
  const _QuestionView({
    super.key,
    required this.logo,
    required this.question,
    required this.newbie,
    required this.veteran,
    required this.onNewbie,
    required this.onVeteran,
  });

  final Animation<double> logo;
  final Animation<double> question;
  final Animation<double> newbie;
  final Animation<double> veteran;
  final VoidCallback onNewbie;
  final VoidCallback onVeteran;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final newbieCard = _Rise(
      animation: newbie,
      child: _ChoiceCard(
        icon: Lucide.Compass,
        title: l10n.novaWelcomeNewbie,
        subtitle: l10n.novaWelcomeNewbieSub,
        highlighted: true,
        onTap: onNewbie,
      ),
    );
    final veteranCard = _Rise(
      animation: veteran,
      child: _ChoiceCard(
        icon: Lucide.Sparkles,
        title: l10n.novaWelcomeVeteran,
        subtitle: l10n.novaWelcomeVeteranSub,
        onTap: onVeteran,
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FadeTransition(
          opacity: logo,
          child: ScaleTransition(
            scale: Tween(begin: 0.82, end: 1.0).animate(logo),
            child: _Logo(color: cs.primary),
          ),
        ),
        const SizedBox(height: 28),
        _Rise(
          animation: question,
          child: Text(
            l10n.novaWelcomeQuestion,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 22,
              height: 1.4,
              fontWeight: AppFontWeights.semibold,
              color: cs.onSurface,
            ),
          ),
        ),
        const SizedBox(height: 36),
        LayoutBuilder(
          builder: (context, c) => c.maxWidth >= 480
              ? IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: newbieCard),
                      const SizedBox(width: 14),
                      Expanded(child: veteranCard),
                    ],
                  ),
                )
              : Column(
                  children: [
                    newbieCard,
                    const SizedBox(height: 12),
                    veteranCard,
                  ],
                ),
        ),
      ],
    );
  }
}

/// Fades in while drifting up a little.
class _Rise extends StatelessWidget {
  const _Rise({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: animation,
    child: SlideTransition(
      position: Tween(
        begin: const Offset(0, 0.18),
        end: Offset.zero,
      ).animate(animation),
      child: child,
    ),
  );
}

class _Logo extends StatelessWidget {
  const _Logo({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 96,
      height: 96,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.28),
            blurRadius: 48,
            spreadRadius: 4,
          ),
        ],
      ),
      child: Image.asset(
        'assets/icons/nova.png',
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}

class _ChoiceCard extends StatefulWidget {
  const _ChoiceCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.highlighted = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  State<_ChoiceCard> createState() => _ChoiceCardState();
}

class _ChoiceCardState extends State<_ChoiceCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = widget.highlighted ? cs.primary : cs.onSurface;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedScale(
        scale: _hover ? 1.02 : 1.0,
        duration: const Duration(milliseconds: 180),
        child: Material(
          color: Color.alphaBlend(
            accent.withValues(alpha: _hover ? 0.10 : 0.06),
            cs.surface,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(
              color: accent.withValues(alpha: widget.highlighted ? 0.35 : 0.14),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(widget.icon, size: 22, color: accent),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.title,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: AppFontWeights.semibold,
                            color: cs.onSurface,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          widget.subtitle,
                          style: TextStyle(
                            fontSize: 13,
                            color: cs.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DoneView extends StatelessWidget {
  const _DoneView({super.key, required this.onStart});

  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final steps = [
      (Lucide.Network, l10n.novaWelcomeDoneStep1),
      (Lucide.Sparkles, l10n.novaWelcomeDoneStep2),
      (Lucide.MessageCircle, l10n.novaWelcomeDoneStep3),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 84,
          height: 84,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [cs.primary, cs.tertiary],
            ),
            boxShadow: [
              BoxShadow(
                color: cs.primary.withValues(alpha: 0.3),
                blurRadius: 36,
              ),
            ],
          ),
          child: Icon(Lucide.Check, size: 40, color: cs.onPrimary),
        ),
        const SizedBox(height: 24),
        Text(
          l10n.novaWelcomeDoneTitle,
          style: TextStyle(
            fontSize: 26,
            fontWeight: AppFontWeights.semibold,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          l10n.novaWelcomeDoneBody,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            height: 1.55,
            color: cs.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 26),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          decoration: BoxDecoration(
            color: cs.onSurface.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cs.onSurface.withValues(alpha: 0.08)),
          ),
          child: Column(
            children: [
              for (var i = 0; i < steps.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    children: [
                      Container(
                        width: 26,
                        height: 26,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: cs.primary.withValues(alpha: 0.14),
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: AppFontWeights.semibold,
                            color: cs.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          steps[i].$2,
                          style: TextStyle(fontSize: 14, color: cs.onSurface),
                        ),
                      ),
                      Icon(
                        steps[i].$1,
                        size: 18,
                        color: cs.onSurface.withValues(alpha: 0.4),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 28),
        SizedBox(
          width: 240,
          child: IosTileButton(
            icon: Lucide.ArrowRight,
            label: l10n.novaWelcomeDoneButton,
            fontSize: 15,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            backgroundColor: cs.primary,
            onTap: onStart,
          ),
        ),
      ],
    );
  }
}
