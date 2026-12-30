import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/scope.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import '../widgets/tab_glyph.dart';
import 'atsu_screen.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'settings_screen.dart';
import 'web_screen.dart';

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  String _current = 'home';
  final Set<String> _visited = {'home'};

  void _select(String id) {
    final app = LumenScope.of(context).app;
    if (!app.visibleTabs.contains(id)) return;
    setState(() {
      _current = id;
      _visited.add(id);
    });
  }

  Future<void> _openSettings() async {
    final scope = LumenScope.of(context);
    if (scope.app.visibleTabs.contains('settings')) {
      _select('settings');
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
    if (!mounted) return;
    // If the Settings tab was switched back on inside the pushed screen,
    // returning should land on the freshly visited content.
    setState(() => _visited.add('home'));
  }

  Widget _buildTab(String id) {
    switch (id) {
      case 'home':
        return HomeScreen(onOpenSettings: _openSettings, onNavigate: _select);
      case 'library':
        return LibraryScreen(onOpenSettings: _openSettings, onNavigate: _select);
      case 'web':
        return WebScreen(onOpenSettings: _openSettings);
      case 'atsu':
        return AtsuScreen(onOpenSettings: _openSettings);
      default:
        return const SettingsScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = LumenScope.of(context).app;
    final tabs = app.visibleTabs;
    if (!tabs.contains(_current)) {
      _current = tabs.contains('home') ? 'home' : tabs.first;
    }
    _visited.add(_current);
    final index = tabs.indexOf(_current);

    // Scaffold gives every tab a Material + DefaultTextStyle ancestor, so no
    // screen can fall back to Flutter's yellow/red error text style.
    return Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          Positioned.fill(
            child: IndexedStack(
              index: index,
              children: [
                for (final id in tabs)
                  KeyedSubtree(
                    key: ValueKey('tab-$id'),
                    child: _visited.contains(id) ? _buildTab(id) : const SizedBox.shrink(),
                  ),
              ],
            ),
          ),
          // Floating Liquid Glass tab bar: a clear, slightly dimmed glass
          // capsule with a soft accent-tinted pill at rest and a completely
          // clear liquid drop - refracting, magnifying and rainbow-fringed -
          // while it is dragged across the tabs. The bar is drawn in Flutter
          // on every platform so the drop can bend the icons and labels
          // underneath it and highlight the one it is over in the accent.
          if (tabs.length > 1)
            Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  // The shader bar is used on every platform: its lens is
                  // what lets the moving drop actually refract the icons and
                  // labels and split the rim into colour, which UIKit's
                  // UIGlassEffect does not do.
                  child: _LiquidTabBar(
                    tabs: tabs,
                    current: _current,
                    onSelect: _select,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Apple-Liquid-Glass bottom bar. At rest it is a capsule of clear, slightly
/// dimmed glass over the content: the selected tab sits on a soft,
/// accent-tinted pill and its icon and label are drawn in the accent colour.
/// When the pill is dragged it turns into a completely clear drop of liquid
/// glass - no fill and no tint - swelling and stretching with the drag speed
/// while its own lens bends the icons and labels underneath, fringed with
/// chromatic and rainbow dispersion at the rim. Whichever tab is under the
/// drop is highlighted in the accent colour live. On release the drop thins
/// and settles with a gentle overshoot, and the tinted pill fades back in.
class _LiquidTabBar extends StatefulWidget {
  final List<String> tabs;
  final String current;
  final ValueChanged<String> onSelect;

  const _LiquidTabBar({required this.tabs, required this.current, required this.onSelect});

  @override
  State<_LiquidTabBar> createState() => _LiquidTabBarState();
}

class _LiquidTabBarState extends State<_LiquidTabBar> {
  static const double _height = 62;
  static const double _inset = 5;

  /// Gentle overshoot for the release snap, so the drop settles like a bead
  /// of liquid instead of stopping dead.
  static const Curve _snapCurve = Cubic(0.22, 1.28, 0.36, 1.0);

  /// How much the clear drop swells above the resting pill while it moves.
  static const double _liftScale = 1.16;

  /// Left edge of the pill while it is being dragged; null when it rests on
  /// the selected tab's slot.
  double? _dragX;

  /// Smoothed horizontal drag speed in logical pixels per second, and the
  /// 0..1 stretch it maps to while the pill is being dragged.
  double _dragVelocity = 0;
  double _dragStretch = 0;
  Duration? _dragStamp;

  /// True between releasing a drag and the drop finishing its spring to the
  /// nearest slot: the clear drop stays on top and keeps moving until then,
  /// while the tinted resting pill waits underneath.
  bool _settling = false;

  void _dragStart(double slotLeft) {
    setState(() {
      _dragX = slotLeft;
      _dragVelocity = 0;
      _dragStretch = 0;
      _dragStamp = null;
      _settling = false;
    });
  }

  void _dragUpdate(DragUpdateDetails details, double width, double cellWidth, double pillWidth) {
    final cur = _dragX;
    if (cur == null) return;
    final dx = details.delta.dx;
    final stamp = details.sourceTimeStamp;
    final last = _dragStamp;
    final micros = (stamp != null && last != null) ? (stamp - last).inMicroseconds : 16000;
    _dragStamp = stamp;
    if (micros > 0) {
      final instant = dx / (micros / 1e6);
      _dragVelocity = _dragVelocity * 0.55 + instant * 0.45;
      _dragStretch = (_dragVelocity.abs() / 1500).clamp(0.0, 1.0).toDouble();
    }
    final maxLeft = width - _inset - pillWidth;
    final next = (cur + dx).clamp(_inset, maxLeft < _inset ? _inset : maxLeft).toDouble();
    final center = next + pillWidth / 2;
    final index = (center / cellWidth).floor().clamp(0, widget.tabs.length - 1);
    setState(() => _dragX = next);
    final id = widget.tabs[index];
    if (id != widget.current) widget.onSelect(id);
  }

  void _dragEnd() {
    if (_dragX == null) return;
    setState(() {
      _dragX = null;
      _dragVelocity = 0;
      _dragStretch = 0;
      _dragStamp = null;
      // Keep the clear drop on top while AnimatedPositioned springs it to
      // the selected slot; _settleComplete hands back to the tinted pill.
      _settling = true;
    });
  }

  /// Called when the pill's position animation finishes: after a drag the
  /// drop has landed, so the resting tinted capsule can take over again.
  void _settleComplete() {
    if (!mounted || !_settling || _dragX != null) return;
    setState(() => _settling = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final dark = c.isDark;
    final tabs = widget.tabs;
    final radius = _height / 2;
    final pillRadius = (_height - 2 - _inset * 2) / 2;
    final rimTop = Colors.white.withValues(alpha: dark ? (c.pureBlack ? 0.26 : 0.32) : 0.95);
    final rimBottom = dark ? Colors.white.withValues(alpha: 0.08) : c.border;
    // The bar sits a little dimmer than the content behind it, like a frosted
    // capsule over artwork, while the pill resting on it stays the brighter,
    // clearly defined piece.
    final barTint = dark
        ? Colors.black.withValues(alpha: c.pureBlack ? 0.22 : 0.17)
        : Colors.black.withValues(alpha: 0.06);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [rimTop, rimBottom]),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.55 : 0.14), blurRadius: 30, offset: const Offset(0, 12)),
          BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.35 : 0.06), blurRadius: 8, offset: const Offset(0, 2)),
        ],
      ),
      padding: const EdgeInsets.all(1),
      child: LiquidGlass(
        key: const ValueKey('liquid-tab-bar-glass'),
        radius: radius - 1,
        // Crystal clear: no frost and no fill at all, so the only thing
        // between the eye and the backdrop is the lens itself. The bar
        // magnifies what is behind it only slightly (zoom) and gives the
        // whole capsule outline an even refracting rim with a chromatic
        // split; a quiet prismatic glow and the thin lit hairline finish it.
        blur: 0,
        zoom: 1.06,
        refract: 18,
        dispersion: 0.24,
        rim: 0.58,
        prism: 0.30,
        child: Container(
          height: _height - 2,
          decoration: BoxDecoration(
            color: barTint,
            borderRadius: BorderRadius.circular(radius - 1),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final n = tabs.length;
              final cellWidth = width / n;
              final pillWidth = cellWidth - _inset * 2 > 0 ? cellWidth - _inset * 2 : 0.0;
              final pillHeight = _height - 2 - _inset * 2;
              final index = tabs.indexOf(widget.current).clamp(0, n - 1);
              final slotLeft = index * cellWidth + _inset;
              final maxLeft = width - _inset - pillWidth;
              final left = (_dragX ?? slotLeft).clamp(_inset, maxLeft < _inset ? _inset : maxLeft).toDouble();
              final dragging = _dragX != null;
              // While the finger holds the pill - and while the released drop
              // springs home (and Liquid Glass is on) - the resting tinted
              // capsule hides and the clear drop takes over on top of the
              // icons, so its lens can bend them underneath. When the spring
              // finishes the drop hands back to the tinted pill, which fades
              // in underneath. With Liquid Glass off there is no lens, so the
              // flat pill below simply follows the finger as before.
              final dropActive = (dragging || _settling) && c.glassEnabled;
              final slideDuration = dragging ? Duration.zero : const Duration(milliseconds: 340);
              final slideCurve = dragging ? Curves.linear : _snapCurve;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => _dragStart(slotLeft),
                onHorizontalDragUpdate: (d) => _dragUpdate(d, width, cellWidth, pillWidth),
                onHorizontalDragEnd: (_) => _dragEnd(),
                onHorizontalDragCancel: _dragEnd,
                child: Stack(
                  children: [
                    // The resting pill: a soft, accent-tinted capsule that
                    // sits UNDER the icons and labels, so the active glyph
                    // stays crisp in the accent colour.
                    AnimatedPositioned(
                      key: const ValueKey('tab-rest-pill'),
                      duration: slideDuration,
                      curve: slideCurve,
                      left: left,
                      top: _inset,
                      width: pillWidth,
                      height: pillHeight,
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: dropActive ? 0.0 : 1.0,
                          duration: const Duration(milliseconds: 150),
                          curve: Curves.easeOut,
                          child: _RestingPill(radius: pillRadius),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        for (final id in tabs)
                          Expanded(
                            child: _NavItem(
                              id: id,
                              selected: id == widget.current,
                              onTap: () => widget.onSelect(id),
                            ),
                          ),
                      ],
                    ),
                    // The moving drop: completely clear Liquid Glass on TOP
                    // of the row, so the icons and labels show through its
                    // magnifying, refracting lens while it is held. It is
                    // swapped in and out with Visibility rather than faded:
                    // an opacity layer around a BackdropFilter would cut the
                    // lens off from the icons it needs to refract.
                    AnimatedPositioned(
                      key: const ValueKey('tab-selector-pill'),
                      duration: slideDuration,
                      curve: slideCurve,
                      onEnd: _settleComplete,
                      left: left,
                      top: _inset,
                      width: pillWidth,
                      height: pillHeight,
                      child: IgnorePointer(
                        child: Visibility(
                          visible: dropActive,
                          maintainState: true,
                          child: _SelectorPill(lifted: dragging, stretch: dragging ? _dragStretch : 0),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The pill at rest: a soft capsule tinted with the accent colour, sitting
/// beneath the active icon and label. It is deliberately not a clear lens -
/// the liquid drop only appears while the selection is being dragged.
class _RestingPill extends StatelessWidget {
  final double radius;
  const _RestingPill({required this.radius});

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final dark = c.isDark;
    final Color fill;
    final Color edge;
    if (dark) {
      // Muted accent-tinted neutral: enough lavender to belong to the active
      // tab, quiet enough that the accent glyph on top stays the brightest
      // thing on the bar.
      final base = Color.lerp(c.accent, c.glassStrong, c.pureBlack ? 0.56 : 0.62)!;
      fill = Color.lerp(base, Colors.white, 0.10)!.withValues(alpha: 0.86);
      edge = Color.lerp(c.accent, Colors.white, 0.30)!.withValues(alpha: 0.42);
    } else {
      fill = Color.lerp(c.accent, Colors.white, 0.80)!.withValues(alpha: 0.90);
      edge = c.accent.withValues(alpha: 0.28);
    }
    return DecoratedBox(
      key: const ValueKey('tab-rest-pill-fill'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        color: fill,
        border: Border.all(color: edge, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.28 : 0.08),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
    );
  }
}

/// The moving droplet: completely clear Liquid Glass with no fill, no tint
/// and no gradient. It sits above the tabs so its own lens magnifies and
/// refraction-bends the icons and labels underneath, with a calm chromatic
/// rim all the way round (no rainbow fill), and it stretches along the bar
/// and thins slightly as the drag speeds up.
class _SelectorPill extends StatelessWidget {
  final bool lifted;

  /// 0..1 stretch from the current drag speed, so the drop flows like liquid
  /// instead of sliding as a rigid block.
  final double stretch;
  const _SelectorPill({required this.lifted, this.stretch = 0});

  @override
  Widget build(BuildContext context) {
    final dark = context.lc.isDark;
    final radius = (_LiquidTabBarState._height - 2 - _LiquidTabBarState._inset * 2) / 2;
    final rr = BorderRadius.circular(radius);
    final s = stretch.clamp(0.0, 1.0).toDouble();
    return AnimatedScale(
      // The drop swells while it is held and being pulled along the bar.
      scale: lifted ? _LiquidTabBarState._liftScale : 1.0,
      duration: const Duration(milliseconds: 170),
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 80),
        curve: Curves.easeOut,
        transformAlignment: Alignment.center,
        // Liquid stretch: wider along the bar and a touch thinner as the drag
        // speeds up, then eases back when it slows or lands.
        transform: Matrix4.diagonal3Values(1 + 0.30 * s, 1 - 0.14 * s, 1),
        decoration: BoxDecoration(
          borderRadius: rr,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.46 : 0.16),
              blurRadius: 18,
              offset: const Offset(0, 7),
            ),
          ],
        ),
        child: LiquidGlass(
          key: const ValueKey('liquid-drop-lens'),
          radius: radius,
          // Completely clear: no frost, no fill, no tint. A gentle zoom and
          // an even rim band bend whatever icon or label passes under the
          // drop, with a soft chromatic fringe and prism glow around the
          // whole outline. No spectral band: the drop stays glass as it moves.
          blur: 0,
          zoom: 1.07,
          refract: 20,
          dispersion: 0.30,
          rim: 0.62,
          prism: 0.34,
          saturate: 1.25,
          turbulence: 0.35,
          rainbow: 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: rr,
              // Only a hairline edge highlight: there is no fill underneath,
              // so the centre of the drop stays completely clear.
              border: Border.all(color: Colors.white.withValues(alpha: dark ? 0.38 : 0.78), width: 1),
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final String id;
  final bool selected;
  final VoidCallback onTap;
  const _NavItem({required this.id, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final dark = c.isDark;
    // The tab the pill is on (at rest or under the moving drop) is drawn in
    // the accent colour; the others step back in a quieter ink so the active
    // section reads first at a glance.
    final fg = selected
        ? c.accent
        : (dark ? c.text.withValues(alpha: 0.74) : c.text.withValues(alpha: 0.62));
    return Semantics(
      button: true,
      selected: selected,
      label: '${tabLabel(id)} tab',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TabGlyph(id: id, key: ValueKey('tab-icon-$id'), size: 24, color: fg),
            const SizedBox(height: 1),
            Text(
              tabLabel(id),
              key: ValueKey('tab-label-$id'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.15,
                letterSpacing: 0.1,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
