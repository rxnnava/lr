import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme.dart';

/// App background: the solid theme colour (pure black in dark and Pure Black
/// themes) with at most a faint neutral sheen at the top. No coloured glows,
/// so the glass stays neutral grey like Apple Books. Pure Black is completely
/// flat.
class AuroraBackground extends StatelessWidget {
  final Widget child;
  const AuroraBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final sheen = c.pureBlack
        ? null
        : (c.isDark
            ? [Colors.white.withValues(alpha: 0.065), Colors.white.withValues(alpha: 0.0)]
            : [Colors.white.withValues(alpha: 0.85), Colors.white.withValues(alpha: 0.0)]);
    return ColoredBox(
      color: c.bg,
      child: Stack(
        children: [
          if (sheen != null)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(center: const Alignment(0, -1.05), radius: 0.95, colors: sheen),
                  ),
                ),
              ),
            ),
          Positioned.fill(child: child),
        ],
      ),
    );
  }
}

/// Neutral translucent fill, shared by every glass surface. Kept light enough
/// that the backdrop behind the glass stays clearly visible through it, while
/// the frost, restrained refraction and neutral specular rim do the work. Dark
/// modes use a barely-there white tint so the backdrop still bleeds through;
/// light modes rely on a soft white veil. The two stops differ only slightly,
/// so the tint reads as a quiet wash instead of painted shading.
List<Color> _glassFill(LumenColors c) {
  if (c.isDark) {
    return c.pureBlack
        ? [Colors.white.withValues(alpha: 0.036), Colors.white.withValues(alpha: 0.018)]
        : [Colors.white.withValues(alpha: 0.052), Colors.white.withValues(alpha: 0.028)];
  }
  return [Colors.white.withValues(alpha: 0.44), Colors.white.withValues(alpha: 0.28)];
}

/// How strongly [LiquidGlass.blur] is applied in the shader. The full value at
/// device pixels turns the backdrop into fog that hides the refraction, so the
/// shader only receives a light frost (and none at all for surfaces that pass
/// a blur of zero) and the magnification and bend do the work.
const double _kShaderBlurScale = 0.12;

/// Backdrop blur used by the plain Gaussian fallback (when Impeller shader
/// filters are unavailable, e.g. in widget tests).
const double _kFallbackBlurScale = 0.5;

/// Liquid Glass: a clipped backdrop that is softly frosted and gently
/// refracted by `shaders/liquid_glass.frag` when Impeller shader filters are
/// available. The shader frosts the backdrop, keeps its saturation close to
/// natural ([saturate]), magnifies it only slightly around the slab's centre
/// ([zoom]) and bends it towards the rounded edges (a thin lensed rim with
/// restrained dispersion, an organic noise wobble ([turbulence]), a neutral
/// white specular highlight and a fine lit inner rim). There is no coloured
/// prism and no rainbow. A [blur] of zero gives completely clear glass; any
/// positive value adds a soft frost. Every other backend, and widget tests,
/// fall back to a Gaussian blur composed with a saturation colour matrix (and
/// to plain clear glass when [blur] is zero). When Liquid Glass is switched
/// off in Settings the widget draws a flat, solid surface and no backdrop
/// filter at all.
class LiquidGlass extends StatefulWidget {
  final Widget child;
  final double radius;
  final double blur;
  final double refract;
  final double dispersion;
  final double rim;

  /// Strength of the neutral white specular highlight on the lit edge. It is
  /// never coloured: the glass stays neutral grey like Apple's Liquid Glass.
  final double prism;

  /// How much the backdrop behind the glass is magnified, as a lens would.
  /// 1.0 leaves it at actual size; 1.02 makes it 2% larger. Kept very small on
  /// purpose (1.01-1.04): the glass should read as a calm translucent slab,
  /// not a strong magnifying glass. Ignored on the blur fallback used when
  /// shader filters are unavailable.
  final double zoom;

  /// Backdrop colour saturation: 1.0 leaves colours untouched. Defaults to a
  /// restrained 1.12 so colours behind the glass stay true instead of neon.
  final double saturate;

  /// 0..1 strength of the smooth noise that wobbles the refracting rim, so
  /// background elements bend organically near the border instead of along a
  /// perfectly straight outline. Kept low (about 0.1) for a calm surface.
  final double turbulence;

  /// Deprecated and ignored: the glass never adds a rainbow or spectral
  /// hairline. Kept only so older call sites still compile.
  final double rainbow;

  const LiquidGlass({
    super.key,
    required this.child,
    this.radius = 20,
    this.blur = 18,
    this.refract = 8,
    this.dispersion = 0.06,
    this.rim = 0.55,
    this.prism = 0.35,
    this.zoom = 1.02,
    this.saturate = 1.12,
    this.turbulence = 0.15,
    this.rainbow = 0,
  });

  @override
  State<LiquidGlass> createState() => _LiquidGlassState();
}

class _LiquidGlassState extends State<LiquidGlass> {
  static Future<ui.FragmentProgram?>? _program;

  ui.FragmentProgram? _loaded;
  ui.ImageFilter? _filter;
  String _filterKey = '';
  bool _unavailable = false;

  bool get _supported {
    try {
      return ui.ImageFilter.isShaderFilterSupported;
    } catch (_) {
      return false;
    }
  }

  static Future<ui.FragmentProgram?> _load() async {
    try {
      return await ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
    } catch (_) {
      return null;
    }
  }

  /// 4x5 colour matrix that scales saturation by [s] (0 = grey, 1 = original).
  static List<double> _saturationMatrix(double s) {
    const lr = 0.2126, lg = 0.7152, lb = 0.0722;
    final inv = 1.0 - s;
    final r = lr * inv, g = lg * inv, b = lb * inv;
    return <double>[
      r + s, g, b, 0, 0,
      r, g + s, b, 0, 0,
      r, g, b + s, 0, 0,
      0, 0, 0, 1, 0,
    ];
  }

  @override
  void initState() {
    super.initState();
    if (!_supported) {
      _unavailable = true;
      return;
    }
    final future = _program ??= _load();
    future.then((program) {
      if (!mounted) return;
      setState(() {
        _loaded = program;
        if (program == null) _unavailable = true;
      });
    });
  }

  /// Builds (or reuses) the shader filter for the current bounds. A fresh
  /// shader is created whenever the size, pixel ratio or glass parameters
  /// change, because the filter captures the uniform values at creation.
  ui.ImageFilter? _filterFor(BoxConstraints constraints, double dpr) {
    final program = _loaded;
    if (program == null || _unavailable) return null;
    final w = constraints.maxWidth;
    final h = constraints.maxHeight;
    if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) return null;
    final key = '${w.toStringAsFixed(1)}|${h.toStringAsFixed(1)}|$dpr|${widget.radius}|${widget.blur}|${widget.refract}|${widget.dispersion}|${widget.rim}|${widget.prism}|${widget.zoom}|${widget.saturate}|${widget.turbulence}|${widget.rainbow}';
    if (key == _filterKey) return _filter;
    try {
      final shader = program.fragmentShader();
      // Floats 0-1 are u_size, which the engine fills in from the bound
      // texture; the remaining floats follow the shader's declaration order.
      shader.setFloat(2, widget.radius * dpr);
      shader.setFloat(3, widget.blur * dpr * _kShaderBlurScale);
      shader.setFloat(4, widget.refract * dpr);
      shader.setFloat(5, widget.dispersion);
      shader.setFloat(6, widget.rim);
      shader.setFloat(7, widget.prism);
      shader.setFloat(8, widget.zoom);
      shader.setFloat(9, widget.saturate);
      shader.setFloat(10, widget.turbulence);
      shader.setFloat(11, widget.rainbow);
      _filter = ui.ImageFilter.shader(shader);
      _filterKey = key;
      return _filter;
    } catch (_) {
      _unavailable = true;
      return null;
    }
  }

  /// Flat surface used instead of glass when Liquid Glass is off. Opaque
  /// enough that panels, the tab bar and the selector pill stay legible
  /// without any blur, shadow of a backdrop or refraction.
  static Color _solidFill(LumenColors c) {
    if (c.isDark) {
      return (c.pureBlack ? const Color(0xFF131315) : const Color(0xFF18181B)).withValues(alpha: 0.97);
    }
    return const Color(0xFFF8F8FB).withValues(alpha: 0.97);
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.child;
    final lc = context.lc;
    final radius = BorderRadius.circular(widget.radius);
    if (!lc.glassEnabled) {
      return ClipRRect(borderRadius: radius, child: ColoredBox(color: _solidFill(lc), child: content));
    }
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    return ClipRRect(
      borderRadius: radius,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final shaderFilter = _filterFor(constraints, dpr);
          if (shaderFilter != null) return BackdropFilter(filter: shaderFilter, child: content);
          if (widget.blur <= 0) return content;
          final sigma = widget.blur * _kFallbackBlurScale;
          final blurred = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma);
          final frosted = widget.saturate == 1.0
              ? blurred
              : ui.ImageFilter.compose(
                  outer: ui.ColorFilter.matrix(_saturationMatrix(widget.saturate)),
                  inner: blurred,
                );
          return BackdropFilter(filter: frosted, child: content);
        },
      ),
    );
  }
}

/// Tracks pointer hover and press state for an interactive glass surface and
/// reports it through callbacks. It sits beside the child's own gesture
/// handling (never claiming the pointer), so taps, long-presses and scrolls
/// keep working exactly as before.
class _HoverRegion extends StatelessWidget {
  final Widget child;
  final bool enabled;
  final ValueChanged<bool> onHover;
  final ValueChanged<bool> onDown;

  const _HoverRegion({required this.child, required this.enabled, required this.onHover, required this.onDown});

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: enabled ? (_) => onHover(true) : null,
      onExit: enabled
          ? (_) {
              onHover(false);
              onDown(false);
            }
          : null,
      child: Listener(
        onPointerDown: enabled ? (_) => onDown(true) : null,
        onPointerUp: enabled ? (_) => onDown(false) : null,
        onPointerCancel: enabled ? (_) => onDown(false) : null,
        child: child,
      ),
    );
  }
}

/// Adds a subtle hover lift and press dip to an interactive control. Uses
/// [AnimatedScale], which only transforms paint, so layout never shifts.
class _PressScale extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final double hoverScale;
  final double pressScale;

  const _PressScale({required this.child, this.enabled = true, this.hoverScale = 1.0, this.pressScale = 0.96});

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale> {
  bool _hover = false;
  bool _down = false;

  void _setHover(bool v) {
    if (_hover != v) setState(() => _hover = v);
  }

  void _setDown(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.enabled;
    final scale = !on ? 1.0 : (_down ? widget.pressScale : (_hover ? widget.hoverScale : 1.0));
    return _HoverRegion(
      enabled: on,
      onHover: _setHover,
      onDown: _setDown,
      child: AnimatedScale(
        scale: scale,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// Rounded Liquid Glass surface: a softly frosted, translucent lens over a
/// faint neutral tint, with a thin 1px hairline rim and a soft drop shadow.
/// Its refraction is restrained so text and covers behind it stay readable.
/// Nothing is painted on top of the glass - no specular gloss, diagonal sheen
/// or inner shade. Surfaces with an [onTap] or [onLongPress] also lift
/// slightly on hover, dip on press, and keep the standard ink ripple. Pass a
/// blur of 0 for completely clear glass (used by long scrolling lists).
class GlassPanel extends StatefulWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final double blur;
  final Color? color;
  final Color? borderColor;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double? width;
  final double? height;

  const GlassPanel({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.radius = 20,
    this.blur = 8,
    this.color,
    this.borderColor,
    this.onTap,
    this.onLongPress,
    this.width,
    this.height,
  });

  @override
  State<GlassPanel> createState() => _GlassPanelState();
}

class _GlassPanelState extends State<GlassPanel> {
  bool _hover = false;
  bool _down = false;

  void _setHover(bool v) {
    if (_hover != v) setState(() => _hover = v);
  }

  void _setDown(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final dark = c.isDark;
    final interactive = widget.onTap != null || widget.onLongPress != null;
    final outerR = widget.radius;
    final rr = BorderRadius.circular(outerR);
    final innerR = outerR > 1 ? outerR - 1 : outerR;
    final innerRadius = BorderRadius.circular(innerR);

    Widget body = Padding(padding: widget.padding ?? EdgeInsets.zero, child: widget.child);
    if (interactive) {
      body = Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          borderRadius: innerRadius,
          splashColor: c.accent.withValues(alpha: 0.16),
          highlightColor: c.accent.withValues(alpha: 0.07),
          child: body,
        ),
      );
    }

    // Soft frosted lens, then only a faint translucent tint and an optional
    // colour wash under the content. No painted gloss, sheen or inner shade:
    // the frost, gentle refraction, hairline rim and backdrop do the work.
    // StackFit.passthrough keeps the exact layout constraints the panel's
    // body always received, so existing layouts are untouched.
    final inner = LiquidGlass(
      radius: innerR,
      blur: widget.blur,
      zoom: 1.015,
      refract: (outerR * 0.55).clamp(4.0, 16.0).toDouble(),
      dispersion: 0.06,
      rim: 0.55,
      prism: 0.30,
      turbulence: 0.15,
      saturate: 1.12,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: innerRadius,
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: _glassFill(c)),
        ),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            if (widget.color != null)
              Positioned.fill(
                child: DecoratedBox(decoration: BoxDecoration(color: widget.color, borderRadius: innerRadius)),
              ),
            body,
          ],
        ),
      ),
    );

    // 1px hairline border: brighter white on the lit top-left, quiet in the
    // bottom-right. Opacity tunes per theme (brightest in light mode, where
    // the surface behind is pale, dimmer in dark and quietest in Pure Black).
    final rimTop = widget.borderColor ?? Colors.white.withValues(alpha: dark ? (c.pureBlack ? 0.30 : 0.38) : 0.98);
    final rimBottom = widget.borderColor ?? (dark ? Colors.white.withValues(alpha: 0.09) : c.border.withValues(alpha: 0.85));
    final scale = !interactive ? 1.0 : (_down ? 0.985 : (_hover ? 1.012 : 1.0));

    return Padding(
      padding: widget.margin ?? EdgeInsets.zero,
      child: _HoverRegion(
        enabled: interactive,
        onHover: _setHover,
        onDown: _setDown,
        child: AnimatedScale(
          scale: scale,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          child: SizedBox(
            width: widget.width,
            height: widget.height,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: rr,
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [rimTop, rimBottom]),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.46 : 0.10),
                    blurRadius: 28,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.all(1),
                child: ClipRRect(borderRadius: innerRadius, child: inner),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class GlassIconButton extends StatefulWidget {
  final IconData icon;
  final VoidCallback? onPressed;
  final String tooltip;
  final bool selected;
  final double size;
  final Color? iconColor;

  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.selected = false,
    this.size = 40,
    this.iconColor,
  });

  @override
  State<GlassIconButton> createState() => _GlassIconButtonState();
}

class _GlassIconButtonState extends State<GlassIconButton> {
  bool _hover = false;
  bool _down = false;

  void _setHover(bool v) {
    if (_hover != v) setState(() => _hover = v);
  }

  void _setDown(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final dark = c.isDark;
    final size = widget.size;
    final active = widget.selected;
    final enabled = widget.onPressed != null;
    final fg = widget.iconColor ?? (active ? c.accent : c.text);
    // A clear lens: only a whisper of tint over the refracting backdrop, so
    // the icon floats on glass instead of on a painted fill.
    final fill = active
        ? c.accent.withValues(alpha: dark ? 0.26 : 0.18)
        : Colors.white.withValues(alpha: dark ? (c.pureBlack ? 0.028 : 0.038) : 0.16);
    final hairline = active
        ? Color.lerp(c.accent, Colors.white, 0.35)!
        : (dark ? Colors.white.withValues(alpha: c.pureBlack ? 0.22 : 0.30) : c.border.withValues(alpha: 0.80));
    final scale = !enabled ? 1.0 : (_down ? 0.93 : (_hover ? 1.06 : 1.0));

    return Tooltip(
      message: widget.tooltip,
      child: _HoverRegion(
        enabled: enabled,
        onHover: _setHover,
        onDown: _setDown,
        child: AnimatedScale(
          scale: scale,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: (active ? c.accent : Colors.black).withValues(alpha: dark ? (active ? 0.26 : 0.34) : (active ? 0.16 : 0.09)),
                  blurRadius: 14,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            // Softly frosted glass that bends the backdrop like a small lens.
            // No painted highlights: only a faint tint and a hairline.
            child: LiquidGlass(
              radius: size / 2,
              blur: 10,
              zoom: 1.03,
              refract: (size * 0.24).clamp(4.0, 10.0).toDouble(),
              dispersion: 0.05,
              rim: 0.55,
              prism: 0.25,
              turbulence: 0.12,
              saturate: 1.12,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: fill,
                  border: Border.all(color: hairline, width: 1),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: widget.onPressed,
                    customBorder: const CircleBorder(),
                    splashColor: c.accent.withValues(alpha: 0.18),
                    highlightColor: c.accent.withValues(alpha: 0.08),
                    child: SizedBox(
                      width: size,
                      height: size,
                      child: Icon(widget.icon, size: size * 0.5, color: fg),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}


class ScreenHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget> actions;

  const ScreenHeader({super.key, required this.title, this.subtitle, this.leading, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 16, 10),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 10)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'New York',
                    fontFamilyFallback: const ['Georgia'],
                    fontSize: 31,
                    height: 1.12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: c.text,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: c.subtext, fontWeight: FontWeight.w500)),
                  ),
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

class GlassTag extends StatelessWidget {
  final String text;
  final Color? color;
  final IconData? icon;
  const GlassTag({super.key, required this.text, this.color, this.icon});

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final dark = c.isDark;
    final tint = color ?? c.accent;
    // A small frosted lens: the tag refracts the backdrop like the bigger
    // controls, with only a faint tint and a hairline around it.
    return LiquidGlass(
      radius: 8,
      blur: 6,
      zoom: 1.01,
      refract: 3.5,
      dispersion: 0.04,
      rim: 0.45,
      prism: 0.18,
      turbulence: 0.08,
      saturate: 1.08,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          color: tint.withValues(alpha: dark ? 0.16 : 0.12),
          border: Border.all(
            color: dark
                ? Colors.white.withValues(alpha: c.pureBlack ? 0.20 : 0.26)
                : Colors.white.withValues(alpha: 0.75),
            width: 1,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 11, color: tint), const SizedBox(width: 4)],
              Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: tint)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact Liquid Glass pill for chips, filters and small tool buttons. An
/// unselected chip is a clear, unfrosted lens: it magnifies and refracts the
/// backdrop through [LiquidGlass] and carries only a 1px lit hairline border,
/// with no painted highlights or hover sheen. A selected chip is a saturated
/// accent bead (opaque, so it needs no backdrop lens). Both lift on hover and
/// dip on press.
class GlassChip extends StatefulWidget {
  /// Chip content (label, icon, or both).
  final Widget child;
  final bool selected;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final double radius;

  /// Selection colour; defaults to the theme accent.
  final Color? accent;
  final double? width;
  final double? height;

  const GlassChip({
    super.key,
    required this.child,
    this.selected = false,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    this.radius = 12,
    this.accent,
    this.width,
    this.height,
  });

  @override
  State<GlassChip> createState() => _GlassChipState();
}

class _GlassChipState extends State<GlassChip> {
  bool _hover = false;
  bool _down = false;

  void _setHover(bool v) {
    if (_hover != v) setState(() => _hover = v);
  }

  void _setDown(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final dark = c.isDark;
    final on = widget.onTap != null;
    final selected = widget.selected;
    final accent = widget.accent ?? c.accent;
    final outerR = widget.radius;
    final innerR = outerR > 1 ? outerR - 1 : outerR;
    final rr = BorderRadius.circular(outerR);
    final innerRadius = BorderRadius.circular(innerR);

    // Selected: a flat accent bead (opaque, so it needs no lens). Unselected:
    // a clear lens with only a faint tint, no painted gloss or hover sheen.
    final fill = selected
        ? Color.lerp(accent, Colors.black, 0.05)!.withValues(alpha: 0.97)
        : Colors.white.withValues(alpha: dark ? (c.pureBlack ? 0.026 : 0.038) : 0.16);
    final hairline = selected
        ? Color.lerp(accent, Colors.white, 0.40)!
        : (dark ? Colors.white.withValues(alpha: c.pureBlack ? 0.22 : 0.28) : c.border.withValues(alpha: 0.80));
    final shadow = [
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? (selected ? 0.36 : 0.30) : (selected ? 0.14 : 0.08)),
        blurRadius: selected ? 12 : 10,
        offset: const Offset(0, 3),
      ),
    ];
    final scale = !on ? 1.0 : (_down ? 0.95 : (_hover ? 1.045 : 1.0));

    Widget body = Padding(padding: widget.padding, child: widget.child);
    if (selected) {
      body = DecoratedBox(
        decoration: BoxDecoration(borderRadius: innerRadius, color: fill),
        child: body,
      );
    } else {
      // Softly frosted lens: the chip gently bends whatever passes behind it,
      // with only a faint tint for legibility.
      body = LiquidGlass(
        radius: innerR,
        blur: 8,
        zoom: 1.015,
        refract: (innerR + 1).clamp(4.0, 10.0).toDouble(),
        dispersion: 0.05,
        rim: 0.50,
        prism: 0.22,
        turbulence: 0.12,
        saturate: 1.12,
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: innerRadius, color: fill),
          child: body,
        ),
      );
    }

    return _HoverRegion(
      enabled: on,
      onHover: _setHover,
      onDown: _setDown,
      child: AnimatedScale(
        scale: scale,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: widget.width,
            height: widget.height,
            padding: const EdgeInsets.all(1),
            decoration: BoxDecoration(
              borderRadius: rr,
              color: hairline,
              boxShadow: shadow,
            ),
            child: ClipRRect(borderRadius: innerRadius, child: body),
          ),
        ),
      ),
    );
  }
}

class GlassSegmented<T> extends StatelessWidget {
  final List<T> values;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onChanged;
  final bool expand;

  const GlassSegmented({
    super.key,
    required this.values,
    required this.selected,
    required this.label,
    required this.onChanged,
    this.expand = true,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final dark = c.isDark;
    // Apple Books-style neutral control: a clear glass track that refracts
    // the backdrop and a flat, lighter translucent pill for the selected
    // value (no accent fill, no painted highlights or shading).
    final children = values.map((v) {
      final active = v == selected;
      return Expanded(
        flex: expand ? 1 : 0,
        child: _PressScale(
          hoverScale: 1.0,
          pressScale: 0.96,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(v),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
              decoration: BoxDecoration(
                color: active
                    ? (dark
                        ? Colors.white.withValues(alpha: c.pureBlack ? 0.11 : 0.14)
                        : Colors.white.withValues(alpha: 0.66))
                    : null,
                borderRadius: BorderRadius.circular(13),
                border: active ? Border.all(color: Colors.white.withValues(alpha: dark ? 0.24 : 0.90), width: 1) : null,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label(v),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: TextStyle(fontSize: 13, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: active ? c.text : c.subtext),
                ),
              ),
            ),
          ),
        ),
      );
    }).toList();
    // Flat 1px hairline rim plus a soft drop shadow.
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: dark ? Colors.white.withValues(alpha: c.pureBlack ? 0.24 : 0.30) : c.border.withValues(alpha: 0.80),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.36 : 0.09), blurRadius: 22, offset: const Offset(0, 8)),
        ],
      ),
      padding: const EdgeInsets.all(1),
      // Softly frosted glass track that gently bends the backdrop; no painted
      // highlights, so only the frost, lens and hairline define it.
      child: LiquidGlass(
        radius: 17,
        blur: 10,
        zoom: 1.02,
        refract: 10,
        dispersion: 0.06,
        rim: 0.55,
        prism: 0.25,
        turbulence: 0.12,
        saturate: 1.12,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: Colors.white.withValues(alpha: dark ? (c.pureBlack ? 0.028 : 0.040) : 0.18),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Row(children: children),
          ),
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final List<Widget> actions;
  const EmptyState({super.key, required this.icon, required this.title, required this.message, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: c.accent.withValues(alpha: 0.14),
                border: Border.all(color: Colors.white.withValues(alpha: c.isDark ? 0.20 : 0.7)),
              ),
              child: Icon(icon, color: c.accent, size: 26),
            ),
            const SizedBox(height: 14),
            Text(title, textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text)),
            const SizedBox(height: 6),
            Text(message, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, height: 1.45, color: c.subtext)),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 18),
              Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: actions),
            ],
          ],
        ),
      ),
    );
  }
}

class GradientButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool compact;
  const GradientButton({super.key, required this.label, this.icon, this.onPressed, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final dark = c.isDark;
    final disabled = onPressed == null;
    const radius = 13.0;
    final rr = BorderRadius.circular(radius);
    final fg = c.onAccent;
    return _PressScale(
      enabled: !disabled,
      hoverScale: 1.025,
      pressScale: 0.96,
      child: Opacity(
        opacity: disabled ? 0.45 : 1,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: rr,
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.30 : 0.09), blurRadius: 12, offset: const Offset(0, 4)),
            ],
          ),
          // Accent-tinted Liquid Glass: the same softly frosted lens as every
          // other control, laid over a flat accent tint (no gloss, no gradient
          // shading and no coloured glow).
          child: LiquidGlass(
            radius: radius,
            blur: 8,
            zoom: 1.015,
            refract: 8,
            dispersion: 0.05,
            rim: 0.55,
            prism: 0.25,
            turbulence: 0.10,
            saturate: 1.12,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: rr,
                color: c.accent.withValues(alpha: 0.95),
                border: Border.all(color: Colors.white.withValues(alpha: dark ? 0.26 : 0.45), width: 1),
              ),
              child: Material(
                color: Colors.transparent,
                borderRadius: rr,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onPressed,
                  splashColor: fg.withValues(alpha: 0.16),
                  highlightColor: fg.withValues(alpha: 0.08),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 18, vertical: compact ? 10 : 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[Icon(icon, size: compact ? 16 : 18, color: fg), const SizedBox(width: 6)],
                        Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: compact ? 13.5 : 14.5)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SoftButton extends StatefulWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  const SoftButton({super.key, required this.label, this.icon, this.onPressed});

  @override
  State<SoftButton> createState() => _SoftButtonState();
}

class _SoftButtonState extends State<SoftButton> {
  bool _hover = false;
  bool _down = false;

  void _setHover(bool v) {
    if (_hover != v) setState(() => _hover = v);
  }

  void _setDown(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final icon = widget.icon;
    final onPressed = widget.onPressed;
    final c = context.lc;
    final dark = c.isDark;
    final on = onPressed != null;
    const radius = 13.0;
    return _HoverRegion(
      enabled: on,
      onHover: _setHover,
      onDown: _setDown,
      child: AnimatedScale(
        scale: !on ? 1.0 : (_down ? 0.96 : (_hover ? 1.025 : 1.0)),
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        child: Opacity(
          opacity: on ? 1 : 0.45,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.26 : 0.07), blurRadius: 10, offset: const Offset(0, 4))],
            ),
            // A softly frosted glass pill: the backdrop is gently bent through
            // it, with an accent label instead of a painted accent fill.
            child: LiquidGlass(
              radius: radius,
              blur: 8,
              zoom: 1.015,
              refract: 7,
              dispersion: 0.05,
              rim: 0.50,
              prism: 0.22,
              turbulence: 0.10,
              saturate: 1.12,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  color: Colors.white.withValues(alpha: dark ? (c.pureBlack ? 0.028 : 0.040) : 0.16),
                  border: Border.all(
                    color: dark ? Colors.white.withValues(alpha: c.pureBlack ? 0.22 : 0.28) : c.border.withValues(alpha: 0.80),
                    width: 1,
                  ),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: onPressed,
                    borderRadius: BorderRadius.circular(radius),
                    splashColor: c.accent.withValues(alpha: 0.16),
                    highlightColor: c.accent.withValues(alpha: 0.07),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (icon != null) ...[Icon(icon, size: 16, color: c.accent), const SizedBox(width: 6)],
                          Text(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: c.accent)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Color coverColorFor(String title) {
  const palette = [
    [Color(0xFF4F46E5), Color(0xFF7C3AED)],
    [Color(0xFF0F766E), Color(0xFF14B8A6)],
    [Color(0xFF9F1239), Color(0xFFF43F5E)],
    [Color(0xFF1D4ED8), Color(0xFF38BDF8)],
    [Color(0xFF92400E), Color(0xFFF59E0B)],
    [Color(0xFF3730A3), Color(0xFFEC4899)],
  ];
  final pair = palette[title.hashCode.abs() % palette.length];
  return pair.first;
}
