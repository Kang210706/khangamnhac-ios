import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';
import 'track_widgets.dart';

const Duration kMicroDuration = Duration(milliseconds: 140);
const Curve kMicroCurve = Curves.easeOutCubic;

class ResponsiveCenter extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  final AlignmentGeometry alignment;
  final double? heightFactor;

  const ResponsiveCenter({
    super.key,
    required this.child,
    this.maxWidth = 1100,
    this.alignment = Alignment.topCenter,
    this.heightFactor,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: alignment,
      heightFactor: heightFactor,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

/// Apple-style centered modal dialog with subtle blur + scale/fade motion.
Future<T?> showAppleCenterDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxWidth = 360,
  bool barrierDismissible = true,
}) {
  final isLowEnd = KhangPerformanceScope.of(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: 'Dismiss',
    barrierColor: Colors.black.withValues(alpha: 0.52),
    transitionDuration: Duration(milliseconds: isLowEnd ? 140 : 220),
    pageBuilder: (ctx, _, __) {
      final p = ctx.palette;
      return SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: maxWidth,
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.82,
              ),
              child: Material(
                color: Colors.transparent,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: isLowEnd
                      ? Container(
                          decoration: BoxDecoration(
                            color: p.panel,
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(color: p.border, width: 0.6),
                          ),
                          child: builder(ctx),
                        )
                      : BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                          child: Container(
                            decoration: BoxDecoration(
                              color: p.isLight
                                  ? const Color(0xF0FFFFFF)
                                  : const Color(0xE81C1C1E),
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(color: p.border, width: 0.6),
                            ),
                            child: builder(ctx),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (_, animation, __, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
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
    return ColoredBox(
      color: p.canvas,
      child: child,
    );
  }
}

class AppleGroupedSection extends StatelessWidget {
  final String? header;
  final String? footer;
  final List<Widget> children;
  final EdgeInsetsGeometry margin;
  final double dividerIndent;

  const AppleGroupedSection({
    super.key,
    this.header,
    this.footer,
    required this.children,
    this.margin = const EdgeInsets.only(bottom: 24),
    this.dividerIndent = 50,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      items.add(children[i]);
      if (i < children.length - 1) {
        items.add(
          Divider(
            height: 0.5,
            thickness: 0.5,
            indent: dividerIndent,
            endIndent: 0,
            color: p.border,
          ),
        );
      }
    }

    return Padding(
      padding: margin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (header != null && header!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                header!.toUpperCase(),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                  color: p.textSecondary,
                ),
              ),
            ),
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: ColoredBox(
              color: p.panel,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: items,
              ),
            ),
          ),
          if (footer != null && footer!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                footer!,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.38,
                  color: p.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class AppleSettingsTile extends StatelessWidget {
  final IconData? icon;
  final Color? iconBgColor;
  final Color? iconColor;
  final String title;
  final Color? titleColor;
  final String? subtitle;
  final String? valueText;
  final Widget? trailing;
  final bool showChevron;
  final VoidCallback? onTap;

  const AppleSettingsTile({
    super.key,
    this.icon,
    this.iconBgColor,
    this.iconColor,
    required this.title,
    this.titleColor,
    this.subtitle,
    this.valueText,
    this.trailing,
    this.showChevron = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasIcon = icon != null;

    final Widget content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 50),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: subtitle != null ? 11 : 10,
        ),
        child: Row(
          children: [
            if (hasIcon) ...[
              SizedBox(
                width: 24,
                child: Center(
                  child: Icon(
                    icon,
                    size: 20,
                    color: iconColor ??
                        (titleColor ?? p.textSecondary.withValues(alpha: 0.92)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.2,
                      color: titleColor ?? p.textPrimary,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.3,
                        color: p.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (valueText != null && valueText!.isNotEmpty) ...[
              const SizedBox(width: 8),
              Flexible(
                flex: 0,
                child: Text(
                  valueText!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    color: p.textSecondary,
                  ),
                ),
              ),
            ],
            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing!,
            ],
            if (showChevron) ...[
              const SizedBox(width: 6),
              Icon(
                CupertinoIcons.chevron_forward,
                size: 14.5,
                color: p.textSecondary.withValues(alpha: 0.55),
              ),
            ],
          ],
        ),
      ),
    );

    if (onTap == null) return content;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap!();
        },
        highlightColor: p.isLight
            ? Colors.black.withValues(alpha: 0.04)
            : Colors.white.withValues(alpha: 0.06),
        splashColor: Colors.transparent,
        child: content,
      ),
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
    this.borderRadius = 14,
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
        border: borderWidth > 0
            ? Border.all(
                color: borderColor ?? p.border,
                width: borderWidth,
              )
            : null,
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
    this.borderRadius = 12,
    this.padding,
    this.margin,
    this.hoverScale = 1.015,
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
    final scale = _pressed ? 0.975 : (_hovered ? widget.hoverScale : 1.0);

    final bgColor = _active ? p.cardHover : p.card;
    final borderColor = widget.isSelected
        ? p.accent.withValues(alpha: 0.45)
        : Colors.transparent;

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
                color: widget.normalGradient == null ? bgColor : null,
                gradient: _active ? widget.hoverGradient : widget.normalGradient,
                borderRadius: BorderRadius.circular(widget.borderRadius),
                border: widget.isSelected
                    ? Border.all(color: borderColor, width: 0.9)
                    : null,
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
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
            decoration: BoxDecoration(
              color: widget.selected
                  ? p.chipActiveBg
                  : (active ? p.cardHover : p.chipInactiveBg),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 13,
                letterSpacing: -0.1,
                fontWeight: widget.selected ? FontWeight.w700 : FontWeight.w500,
                color: widget.selected ? p.chipActiveFg : p.textPrimary,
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
          scale: _pressed ? 0.94 : (_hovered ? 1.06 : 1.0),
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
    final p = context.palette;
    final colors = [
      const Color(0xFFFA2D48),
      const Color(0xFFFF6B81),
      p.textPrimary,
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
