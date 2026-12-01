import 'dart:ui';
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
    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: p.canvas,
              gradient: RadialGradient(
                center: const Alignment(0, -1.05),
                radius: 1.15,
                colors: p.isLight
                    ? [
                        p.accent.withValues(alpha: 0.14),
                        p.canvas.withValues(alpha: 0.0),
                      ]
                    : [
                        p.accent.withValues(alpha: 0.16),
                        const Color(0xFF111827).withValues(alpha: 0.32),
                        p.canvas,
                      ],
              ),
            ),
          ),
        ),
        child,
      ],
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
    this.borderRadius = 20,
    this.padding,
    this.margin,
    this.color,
    this.gradient,
    this.borderColor,
    this.borderWidth = 1,
    this.boxShadow,
    this.blurSigma = 20,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: boxShadow ?? p.softCardShadows,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: gradient == null ? (color ?? p.glassSurface) : null,
              gradient: gradient,
              borderRadius: BorderRadius.circular(borderRadius),
              border: Border.all(
                color: borderColor ?? p.border,
                width: borderWidth,
              ),
            ),
            child: child,
          ),
        ),
      ),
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
    final scale = _pressed
        ? 0.99
        : (_hovered ? widget.hoverScale : 1.0);

    final borderColor = _active
        ? p.borderGlow
        : (widget.isSelected
            ? p.accent.withValues(alpha: 0.42)
            : p.border);

    final gradient = _active
        ? (widget.hoverGradient ?? p.hoverCardGradient)
        : (widget.normalGradient ?? p.cardGradient);

    final content = AnimatedContainer(
      duration: kMicroDuration,
      curve: kMicroCurve,
      padding: widget.padding,
      decoration: BoxDecoration(
        gradient: gradient,
        borderRadius: BorderRadius.circular(widget.borderRadius),
        border: Border.all(color: borderColor, width: 1),
        boxShadow: _active ? p.hoverCardShadows : p.softCardShadows,
      ),
      child: widget.builder(context, _active),
    );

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
            child: widget.enableGlass
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(widget.borderRadius),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                      child: content,
                    ),
                  )
                : content,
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
              ),
              boxShadow: widget.selected || active
                  ? [
                      BoxShadow(
                        color: p.accent.withValues(
                          alpha: widget.selected ? 0.16 : 0.22,
                        ),
                        blurRadius: 12,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : null,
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

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _hovered ? 1.08 : 1.0,
          duration: kMicroDuration,
          curve: kMicroCurve,
          child: Container(
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: p.accent,
              boxShadow: p.accentGlowShadows,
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
