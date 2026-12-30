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
/// that the backdrop behind the glass is clearly visible through it, with the
/// refraction / prismatic rim and specular layers doing the heavy lifting.
/// Dark modes use a barely-there white tint so the saturated backdrop still
/// bleeds through while light modes rely on a brighter white veil.
List<Color> _glassFill(LumenColors c) {
  if (c.isDark) {
    return c.pureBlack
        ? [Colors.white.withValues(alpha: 0.040), Colors.white.withValues(alpha: 0.014)]
        : [Colors.white.withValues(alpha: 0.060), Colors.white.withValues(alpha: 0.024)];
  }
  return [Colors.white.withValues(alpha: 0.52), Colors.white.withValues(alpha: 0.24)];
}

/// How strongly [LiquidGlass.blur] is applied in the shader. The full value at
/// device pixels turns the backdrop into fog that hides the refraction, so the
/// shader only receives a light frost (and none at all for surfaces that pass
/// a blur of zero) and the magnification and bend do the work.
const double _kShaderBlurScale = 0.085;

/// Backdrop blur used by the plain Gaussian fallback (when Impeller shader
/// filters are unavailable, e.g. in widget tests).
const double _kFallbackBlurScale = 0.5;

/// Liquid Glass: a clipped backdrop that is frosted and refracted by
/// `shaders/liquid_glass.frag` when Impeller shader filters are available.
/// The shader frosts the backdrop and boosts its saturation ([saturate]),
/// magnifies it around the slab's centre ([zoom]) and bends it towards the
/// rounded edges (a wide lensed rim with per-channel dispersion, an organic
/// noise wobble ([turbulence]), a green / purple prismatic glow and a fine lit
/// inner rim). A [blur] of zero gives completely clear, unfrosted glass; any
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

  /// Strength of the green (lit edge) / purple (opposite edge) prismatic glow.
  final double prism;

  /// How much the backdrop behind the glass is magnified, as a lens would.
  /// 1.0 leaves it at actual size; 1.16 makes it 16% larger. Ignored on the
  /// blur fallback used when shader filters are unavailable.
  final double zoom;

  /// Backdrop colour saturation (the `saturate(180%)` of CSS glass): 1.0
  /// leaves colours untouched, 1.8 boosts them by 80% so they bleed through
  /// the glass richly.
  final double saturate;

  /// 0..1 strength of the smooth noise that wobbles the refracting rim, so
  /// background elements bend organically near the border instead of along a
  /// perfectly straight outline.
  final double turbulence;

  const LiquidGlass({
    super.key,
    required this.child,
    this.radius = 20,
    this.blur = 20,
    this.refract = 10,
    this.dispersion = 0.14,
    this.rim = 0.5,
    this.prism = 0.65,
    this.zoom = 1.0,
    this.saturate = 1.8,
    this.turbulence = 0.45,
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
    final key = '${w.toStringAsFixed(1)}|${h.toStringAsFixed(1)}|$dpr|${widget.radius}|${widget.blur}|${widget.refract}|${widget.dispersion}|${widget.rim}|${widget.prism}|${widget.zoom}|${widget.saturate}|${widget.turbulence}';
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

/// Layered "inset" specular treatment painted over a glass fill. Flutter's
/// BoxShadow only draws outside a box, so the CSS-style inset highlights are
/// layered inside the clipped slab instead: a brighter white glow along the
/// top-left that fades across the body, a faint diagonal sheen, a subtle dark
/// shade hugging the bottom-right, and a 1px inner contour that together with
/// the outer hairline gives the outline a thick, curved glass edge. All alphas
/// are derived from the active [LumenColors] so light, dark and Pure Black
/// each get their own strength.
class _GlassSpecular extends StatelessWidget {
  final double radius;
  final double gain;

  const _GlassSpecular({required this.radius, this.gain = 1.0});

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final dark = c.isDark;
    final glowA = (dark ? (c.pureBlack ? 0.11 : 0.16) : 0.56) * gain;
    final sheenA = (dark ? 0.035 : 0.11) * gain;
    final shadeA = (dark ? 0.28 : 0.085) * gain;
    final ringA = (dark ? (c.pureBlack ? 0.075 : 0.11) : 0.55) * gain;
    final contourR = radius > 2 ? radius - 2 : 0.0;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Top-left glow fading out towards the centre.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                stops: const [0.0, 0.09, 0.40, 1.0],
                colors: [
                  Colors.white.withValues(alpha: glowA),
                  Colors.white.withValues(alpha: glowA * 0.42),
                  Colors.white.withValues(alpha: 0.0),
                  Colors.white.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
          // Faint diagonal specular band across the body.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: const Alignment(-0.95, -1.0),
                end: const Alignment(0.95, 1.0),
                stops: const [0.0, 0.24, 0.48, 0.74, 1.0],
                colors: [
                  Colors.white.withValues(alpha: 0.0),
                  Colors.white.withValues(alpha: sheenA),
                  Colors.white.withValues(alpha: 0.0),
                  Colors.black.withValues(alpha: shadeA * 0.30),
                  Colors.black.withValues(alpha: shadeA * 0.55),
                ],
              ),
            ),
          ),
          // Bottom-right dark shade for depth.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                stops: const [0.0, 0.58, 0.88, 1.0],
                colors: [
                  Colors.black.withValues(alpha: 0.0),
                  Colors.black.withValues(alpha: 0.0),
                  Colors.black.withValues(alpha: shadeA * 0.45),
                  Colors.black.withValues(alpha: shadeA),
                ],
              ),
            ),
          ),
          // 1px inner contour: the inner lip of the thick glass edge.
          Padding(
            padding: const EdgeInsets.all(1),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(contourR),
                border: Border.all(color: Colors.white.withValues(alpha: ringA), width: 1),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Hover / press highlight: a soft diagonal specular band that fades in over
/// the glass surface. Painted above the fill and below the content.
class _GlassSheen extends StatelessWidget {
  const _GlassSheen();

  @override
  Widget build(BuildContext context) {
    final dark = context.lc.isDark;
    final a = dark ? 0.16 : 0.34;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0.0, 0.20, 0.40, 0.60, 1.0],
          colors: [
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: a),
            Colors.white.withValues(alpha: a * 0.55),
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: 0.0),
          ],
        ),
      ),
    );
  }
}

/// Rounded Liquid Glass surface: a frosted, saturated and refracted backdrop,
/// a translucent gradient fill tuned for light / dark / Pure Black, a 1px
/// hairline border that runs from a bright top-left to a dim bottom-right,
/// layered inset specular highlights and a soft drop shadow. Surfaces with an
/// [onTap] or [onLongPress] also lift slightly and show a specular sheen on
/// hover, dip on press, and keep the standard ink ripple.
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
    this.blur = 20,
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

    // Layer order (bottom to top): translucent tinted fill, optional colour
    // wash, layered specular highlights, hover sheen, then content / ripple.
    // StackFit.passthrough keeps the exact layout constraints the panel's
    // body always received, so existing layouts are untouched.
    Widget inner = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: innerRadius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: _glassFill(c),
        ),
      ),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          if (widget.color != null)
            Positioned.fill(
              child: DecoratedBox(decoration: BoxDecoration(color: widget.color, borderRadius: innerRadius)),
            ),
          Positioned.fill(
            child: _GlassSpecular(
              radius: innerR > 2 ? innerR - 2 : 0,
              gain: _hover ? 1.35 : (_down ? 1.2 : 1.0),
            ),
          ),
          if (interactive)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _down ? 1.0 : (_hover ? 0.85 : 0.0),
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: const _GlassSheen(),
                ),
              ),
            ),
          body,
        ],
      ),
    );
    if (widget.blur > 0) {
      inner = LiquidGlass(
        radius: innerR,
        blur: widget.blur,
        refract: (outerR * 0.85).clamp(6.0, 22.0).toDouble(),
        dispersion: 0.24,
        rim: 0.60,
        prism: 0.65,
        child: inner,
      );
    }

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
        ? [c.accent.withValues(alpha: dark ? 0.30 : 0.22), c.accent.withValues(alpha: dark ? 0.12 : 0.08)]
        : (dark
            ? [Colors.white.withValues(alpha: c.pureBlack ? 0.030 : 0.042), Colors.white.withValues(alpha: 0.010)]
            : [Colors.white.withValues(alpha: 0.20), Colors.white.withValues(alpha: 0.06)]);
    // 1px circular hairline border, lit from the top-left.
    final rim = active
        ? [Color.lerp(c.accent, Colors.white, 0.35)!, c.accent.withValues(alpha: 0.30)]
        : [
            Colors.white.withValues(alpha: dark ? (c.pureBlack ? 0.30 : 0.40) : 0.98),
            dark ? Colors.white.withValues(alpha: 0.10) : c.border.withValues(alpha: 0.85),
          ];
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
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: rim),
              boxShadow: [
                BoxShadow(
                  color: (active ? c.accent : Colors.black).withValues(alpha: dark ? 0.40 : (active ? 0.28 : 0.10)),
                  blurRadius: active ? 16 : 14,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            padding: const EdgeInsets.all(1),
            // Clear, unfrosted glass that bends the backdrop like a small
            // lens. No painted highlights: the refraction itself does the work.
            child: LiquidGlass(
              radius: size > 2 ? (size - 2) / 2 : size / 2,
              blur: 0,
              zoom: 1.12,
              refract: (size * 0.36).clamp(6.0, 14.0).toDouble(),
              dispersion: 0.26,
              rim: 0.55,
              prism: 0.30,
              turbulence: 0.30,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: fill),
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tint.withValues(alpha: dark ? 0.22 : 0.18), tint.withValues(alpha: dark ? 0.10 : 0.08)],
        ),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: dark ? 0.22 : 0.60), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 11, color: tint), const SizedBox(width: 4)],
          Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: tint)),
        ],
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

    final fill = selected
        ? [
            Color.lerp(accent, Colors.white, 0.20)!.withValues(alpha: 0.96),
            Color.lerp(accent, Colors.black, 0.06)!.withValues(alpha: 0.94),
          ]
        : (dark
            ? [
                Colors.white.withValues(alpha: c.pureBlack ? 0.030 : 0.040),
                Colors.white.withValues(alpha: 0.010),
              ]
            : [Colors.white.withValues(alpha: 0.20), Colors.white.withValues(alpha: 0.06)]);
    // 1px hairline: bright top-left fading to a quiet bottom-right.
    final hairline = selected
        ? [Color.lerp(accent, Colors.white, 0.62)!, accent.withValues(alpha: 0.35)]
        : [
            Colors.white.withValues(alpha: dark ? (c.pureBlack ? 0.24 : 0.32) : 0.98),
            dark ? Colors.white.withValues(alpha: 0.07) : c.border.withValues(alpha: 0.85),
          ];
    final shadow = selected
        ? [BoxShadow(color: accent.withValues(alpha: dark ? 0.40 : 0.30), blurRadius: 12, offset: const Offset(0, 4))]
        : [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.30 : 0.07), blurRadius: 10, offset: const Offset(0, 3))];
    final scale = !on ? 1.0 : (_down ? 0.95 : (_hover ? 1.045 : 1.0));

    Widget body = Padding(padding: widget.padding, child: widget.child);
    if (selected) {
      body = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: innerRadius,
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: fill),
        ),
        child: body,
      );
    } else {
      // Clear, unfrosted lens: the chip bends and magnifies whatever passes
      // behind it, with only a faint tint for legibility.
      body = LiquidGlass(
        radius: innerR,
        blur: 0,
        zoom: 1.08,
        refract: (innerR + 3).clamp(6.0, 12.0).toDouble(),
        dispersion: 0.22,
        rim: 0.50,
        prism: 0.28,
        turbulence: 0.30,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: innerRadius,
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: fill),
          ),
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
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: hairline),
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
    // the backdrop and a lifted, lighter translucent pill for the selected
    // value (no accent fill, no painted highlights).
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
                        ? Colors.white.withValues(alpha: c.pureBlack ? 0.10 : 0.13)
                        : Colors.white.withValues(alpha: 0.62))
                    : null,
                borderRadius: BorderRadius.circular(13),
                border: active ? Border.all(color: Colors.white.withValues(alpha: dark ? 0.34 : 0.98), width: 1) : null,
                boxShadow: active
                    ? [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.30 : 0.10), blurRadius: 10, offset: const Offset(0, 3))]
                    : null,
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
    // Outer 1px hairline rim, lit top-left, plus a soft drop shadow.
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: dark ? (c.pureBlack ? 0.28 : 0.36) : 0.98),
            dark ? Colors.white.withValues(alpha: 0.08) : c.border.withValues(alpha: 0.85),
          ],
        ),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.36 : 0.09), blurRadius: 22, offset: const Offset(0, 8)),
        ],
      ),
      padding: const EdgeInsets.all(1),
      // Clear, unfrosted glass track that bends the backdrop; no painted
      // highlights, so only the lens and the lit hairline define it.
      child: LiquidGlass(
        radius: 17,
        blur: 0,
        zoom: 1.12,
        refract: 14,
        dispersion: 0.26,
        rim: 0.55,
        prism: 0.30,
        turbulence: 0.30,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: dark
                  ? [Colors.white.withValues(alpha: c.pureBlack ? 0.028 : 0.036), Colors.white.withValues(alpha: 0.010)]
                  : [Colors.white.withValues(alpha: 0.22), Colors.white.withValues(alpha: 0.09)],
            ),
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
    final disabled = onPressed == null;
    final rr = BorderRadius.circular(13);
    final fg = c.onAccent;
    return _PressScale(
      enabled: !disabled,
      hoverScale: 1.025,
      pressScale: 0.96,
      child: Opacity(
        opacity: disabled ? 0.45 : 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: rr,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color.lerp(c.accent, Colors.white, 0.22)!, c.accent, Color.lerp(c.accent, Colors.black, 0.14)!],
            ),
            boxShadow: [
              BoxShadow(color: c.accent.withValues(alpha: 0.34), blurRadius: 16, offset: const Offset(0, 7)),
            ],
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
            // A clear, unfrosted glass pill: the backdrop is bent through it,
            // with an accent label instead of a painted accent fill.
            child: LiquidGlass(
              radius: radius,
              blur: 0,
              zoom: 1.10,
              refract: 10,
              dispersion: 0.24,
              rim: 0.55,
              prism: 0.30,
              turbulence: 0.30,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: dark
                        ? [Colors.white.withValues(alpha: 0.030), Colors.white.withValues(alpha: 0.010)]
                        : [Colors.white.withValues(alpha: 0.22), Colors.white.withValues(alpha: 0.08)],
                  ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: dark ? (c.pureBlack ? 0.26 : 0.32) : 0.92),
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
