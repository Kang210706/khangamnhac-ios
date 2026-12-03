import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

const Duration kMicroDuration = Duration(milliseconds: 180);
const Curve kMicroCurve = Curves.easeOutCubic;

class ResponsiveCenter extends StatelessWidget {
  final Widget child;
  final double maxWidth;

  const ResponsiveCenter({
    super.key,
    required this.child,
    this.maxWidth = 1100,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

class AmbientStudioBackdrop extends StatelessWidget {
  final Widget child;

  const AmbientStudioBackdrop({
    super.key,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.canvas,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.35, 1.0],
          colors: p.isLight
              ? [
                  p.accent.withValues(alpha: 0.08),
                  p.canvas,
                  p.canvas,
                ]
              : [
                  const Color(0xFF10151C),
                  p.canvas,
                  p.canvas,
                ],
        ),
      ),
      child: child,
    );
  }
}

class GlassContainer extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final Color? color;
  final Gradient? gradient;
  final Color? borderColor;
  final double borderWidth;
  final List<BoxShadow>? boxShadow;
  final double blurSigma;

  const GlassContainer({
    super.key,
    required this.child,
    this.borderRadius = 18,
    this.padding,
    this.margin,
    this.color,
    this.gradient,
    this.borderColor,
    this.borderWidth = 0.5,
    this.boxShadow,
    this.blurSigma = 0,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: gradient == null ? (color ?? p.panel) : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: borderColor ??
              (p.isLight
                  ? Colors.black.withValues(alpha: 0.07)
                  : Colors.white12),
          width: borderWidth,
        ),
        boxShadow: boxShadow,
      ),
      child: child,
    );
  }
}

class InteractiveHoverCard extends StatefulWidget {
  final Widget Function(BuildContext context, bool isHovered) builder;
  final VoidCallback? onTap;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double hoverScale;
  final bool isSelected;
  final bool enableGlass;
  final Gradient? normalGradient;
  final Gradient? hoverGradient;

  const InteractiveHoverCard({
    super.key,
    required this.builder,
    this.onTap,
    this.borderRadius = 16,
    this.padding,
    this.margin,
    this.hoverScale = 1.02,
    this.isSelected = false,
    this.enableGlass = false,
    this.normalGradient,
    this.hoverGradient,
  });

  @override
  State<InteractiveHoverCard> createState() => _InteractiveHoverCardState();
}

class _InteractiveHoverCardState extends State<InteractiveHoverCard> {
  bool _hovered = false;
  bool _pressed = false;

  bool get _active => _hovered || _pressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final scale = _pressed ? 0.99 : (_hovered ? widget.hoverScale : 1.0);

    final borderColor = _active
        ? p.borderGlow
        : (widget.isSelected
            ? p.accent.withValues(alpha: 0.42)
            : (p.isLight
                ? Colors.black.withValues(alpha: 0.06)
                : Colors.white12));

    final gradient = _active
        ? (widget.hoverGradient ?? p.hoverCardGradient)
        : (widget.normalGradient ?? p.cardGradient);

    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: Container(
          margin: widget.margin,
          child: AnimatedScale(
            scale: scale,
            duration: kMicroDuration,
            curve: kMicroCurve,
            child: AnimatedContainer(
              duration: kMicroDuration,
              curve: kMicroCurve,
              padding: widget.padding,
              decoration: BoxDecoration(
                gradient: gradient,
                borderRadius: BorderRadius.circular(widget.borderRadius),
                border: Border.all(color: borderColor, width: 0.5),
              ),
              child: widget.builder(context, _active),
            ),
          ),
        ),
      ),
    );
  }
}

class InteractiveFilterChip extends StatefulWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const InteractiveFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  State<InteractiveFilterChip> createState() => _InteractiveFilterChipState();
}

class _InteractiveFilterChipState extends State<InteractiveFilterChip> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final active = _hovered || _pressed;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: _pressed ? 0.96 : (_hovered ? 1.03 : 1.0),
          duration: kMicroDuration,
          curve: kMicroCurve,
          child: AnimatedContainer(
            duration: kMicroDuration,
            curve: kMicroCurve,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: widget.selected
                  ? p.chipActiveBg
                  : (active
                      ? p.accent.withValues(alpha: 0.14)
                      : p.chipInactiveBg),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: widget.selected
                    ? Colors.transparent
                    : (active ? p.borderGlow : p.border),
                width: 0.5,
              ),
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 12.5,
                letterSpacing: -0.1,
                fontWeight: widget.selected ? FontWeight.w700 : FontWeight.w500,
                color: widget.selected
                    ? p.chipActiveFg
                    : (active ? p.accent : p.textPrimary),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class GlowPlayCircle extends StatefulWidget {
  final bool isPlaying;
  final double size;
  final VoidCallback onTap;

  const GlowPlayCircle({
    super.key,
    required this.isPlaying,
    required this.onTap,
    this.size = 40,
  });

  @override
  State<GlowPlayCircle> createState() => _GlowPlayCircleState();
}

class _GlowPlayCircleState extends State<GlowPlayCircle> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: _pressed ? 0.95 : (_hovered ? 1.06 : 1.0),
          duration: Duration(milliseconds: _pressed ? 90 : 140),
          curve: _pressed ? Curves.easeOut : Curves.easeOutCubic,
          child: Container(
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: p.accent,
            ),
            child: Icon(
              widget.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: widget.size * 0.56,
              color: p.accentContrast,
            ),
          ),
        ),
      ),
    );
  }
}

class TactileScaleButton extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;

  const TactileScaleButton({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.95,
  });

  @override
  State<TactileScaleButton> createState() => _TactileScaleButtonState();
}

class _TactileScaleButtonState extends State<TactileScaleButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: _pressed ? widget.pressedScale : 1.0,
          duration: Duration(milliseconds: _pressed ? 90 : 140),
          curve: _pressed ? Curves.easeOut : Curves.easeOutCubic,
          child: widget.child,
        ),
      ),
    );
  }
}

class ShimmerGradientTitle extends StatefulWidget {
  final String text;
  final double fontSize;

  const ShimmerGradientTitle({
    super.key,
    required this.text,
    this.fontSize = 29,
  });

  @override
  State<ShimmerGradientTitle> createState() => _ShimmerGradientTitleState();
}

class _ShimmerGradientTitleState extends State<ShimmerGradientTitle>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  late final Animation<double> _sineAnim;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    )..repeat(reverse: true);
    _sineAnim = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOutSine,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.of(context);
    if (!enabled && _controller.isAnimating) {
      _controller.stop();
    } else if (enabled && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _controller.stop();
    } else if (state == AppLifecycleState.resumed &&
        TickerMode.of(context) &&
        !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isLight = context.palette.isLight;
    final colors = isLight
        ? const [
            Color(0xFF0A84FF),
            Color(0xFF38BDF8),
            Color(0xFF0F172A),
          ]
        : const [
            Color(0xFF0A84FF),
            Color(0xFF38BDF8),
            Color(0xFFFFFFFF),
          ];

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _sineAnim,
        builder: (context, child) {
          final t = _sineAnim.value;
          final beginX = -1.2 + t * 1.4;
          final endX = 0.2 + t * 1.4;
          return ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (bounds) => LinearGradient(
              begin: Alignment(beginX, 0.0),
              end: Alignment(endX, 0.0),
              colors: colors,
              stops: const [0.0, 0.45, 1.0],
            ).createShader(bounds),
            child: child,
          );
        },
        child: Text(
          widget.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppleTypography.displayFont,
            fontSize: widget.fontSize,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
            height: 1.1,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}
