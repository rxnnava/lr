import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/scope.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import '../widgets/native_glass.dart';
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
          // Floating Liquid Glass tab bar in the spirit of the Apple Books
          // tab bar: an unfrosted lens over a faint neutral shade (a little
          // dimmer than the pill, still clear) that magnifies and refracts
          // the content scrolling beneath it, with a clearer selector pill
          // that can be dragged across the tabs and springs to the nearest
          // one on release.
          if (tabs.length > 1)
            Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  // On iOS 26+ with Liquid Glass on, UIKit draws the bar
                  // with UIGlassEffect; everywhere else (and if anything is
                  // unavailable) this falls back to the Flutter shader bar.
                  child: NativeGlassTabBar(
                    tabs: tabs,
                    current: _current,
                    onSelect: _select,
                    enabled: context.lc.glassEnabled,
                    fallback: _LiquidTabBar(
                      tabs: tabs,
                      current: _current,
                      onSelect: _select,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Apple-Liquid-Glass bottom bar: a clear, magnifying, refracting capsule
/// dimmed only by a faint neutral shade, with a clearer glass selector pill.
/// The pill follows a horizontal drag, stretching with the drag speed, the
/// active tab switches live as the pill crosses each slot, and on release the
/// pill springs to the nearest tab with a gentle overshoot. Tapping a tab
/// still selects it directly.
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

  /// Gentle overshoot for the release snap, so the pill settles like a drop
  /// of liquid instead of stopping dead.
  static const Curve _snapCurve = Cubic(0.22, 1.28, 0.36, 1.0);

  /// Left edge of the pill while it is being dragged; null when it rests on
  /// the selected tab's slot.
  double? _dragX;

  /// Smoothed horizontal drag speed in logical pixels per second, and the
  /// 0..1 stretch it maps to while the pill is being dragged.
  double _dragVelocity = 0;
  double _dragStretch = 0;
  Duration? _dragStamp;

  void _dragStart(double slotLeft) {
    setState(() {
      _dragX = slotLeft;
      _dragVelocity = 0;
      _dragStretch = 0;
      _dragStamp = null;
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
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final dark = c.isDark;
    final tabs = widget.tabs;
    final radius = _height / 2;
    final rimTop = Colors.white.withValues(alpha: dark ? (c.pureBlack ? 0.26 : 0.32) : 0.95);
    final rimBottom = dark ? Colors.white.withValues(alpha: 0.08) : c.border;
    // The bar itself is a little dimmer than the pill: a faint neutral shade
    // sits under the lens so the capsule recedes slightly while staying clear.
    final barTint = dark
        ? Colors.black.withValues(alpha: c.pureBlack ? 0.20 : 0.15)
        : Colors.black.withValues(alpha: 0.05);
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
        // magnifies what is behind it (zoom) and drags it out towards the
        // capsule's edges with a chromatic split; only a quiet prismatic rim
        // and the thin lit hairline finish it. Anything milky here would read
        // as frost and hide the refraction.
        blur: 0,
        zoom: 1.22,
        refract: 26,
        dispersion: 0.34,
        rim: 0.62,
        prism: 0.38,
        // The faint shade lives inside the lens, under the pill, so the pill
        // on top still reads as the clearer, lifted drop of glass.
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
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (_) => _dragStart(slotLeft),
                  onHorizontalDragUpdate: (d) => _dragUpdate(d, width, cellWidth, pillWidth),
                  onHorizontalDragEnd: (_) => _dragEnd(),
                  onHorizontalDragCancel: _dragEnd,
                  child: Stack(
                    children: [
                      AnimatedPositioned(
                        key: const ValueKey('tab-selector-pill'),
                        duration: dragging ? Duration.zero : const Duration(milliseconds: 340),
                        curve: dragging ? Curves.linear : _snapCurve,
                        left: left,
                        top: _inset,
                        width: pillWidth,
                        height: pillHeight,
                        child: _SelectorPill(lifted: dragging, stretch: dragging ? _dragStretch : 0),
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

/// The lifted glass pill that marks the selected tab. It has its own Liquid
/// Glass backdrop, so it magnifies and refracts the bar's clear backdrop once
/// more at its edges as it slides across.
class _SelectorPill extends StatelessWidget {
  final bool lifted;

  /// 0..1 stretch from the current drag speed: the pill elongates along the
  /// bar and thins slightly as it moves faster, so it flows instead of
  /// sliding as a rigid block.
  final double stretch;
  const _SelectorPill({required this.lifted, this.stretch = 0});

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final dark = c.isDark;
    final radius = (_LiquidTabBarState._height - 2 - _LiquidTabBarState._inset * 2) / 2;
    final rr = BorderRadius.circular(radius);
    // With Liquid Glass off the pill sits on a solid bar, so it needs a more
    // opaque fill of its own to stay clearly lifted. With glass on the fill is
    // only a whisper of tint: the pill is its own clear lens and rim resting
    // over the slightly dimmed bar.
    final Color? tint;
    final List<Color>? solid;
    if (c.glassEnabled) {
      tint = dark
          ? Colors.white.withValues(alpha: c.pureBlack ? 0.016 : 0.026)
          : Colors.white.withValues(alpha: 0.18);
      solid = null;
    } else {
      tint = null;
      solid = dark
          ? [Colors.white.withValues(alpha: 0.19), Colors.white.withValues(alpha: 0.11)]
          : [Colors.white.withValues(alpha: 0.98), Colors.white.withValues(alpha: 0.88)];
    }
    return AnimatedScale(
      // The pill swells slightly while it is being slid across the bar.
      scale: lifted ? 1.12 : 1.0,
      duration: const Duration(milliseconds: 170),
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOut,
        transformAlignment: Alignment.center,
        // Liquid stretch: stretches along the bar and thins a little as the
        // drag speeds up, then eases back when it slows or lands.
        transform: Matrix4.diagonal3Values(1 + 0.22 * stretch, 1 - 0.10 * stretch, 1),
        decoration: BoxDecoration(
          borderRadius: rr,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? (lifted ? 0.50 : 0.30) : (lifted ? 0.18 : 0.09)),
              blurRadius: lifted ? 18 : 10,
              offset: Offset(0, lifted ? 7 : 3),
            ),
          ],
        ),
        child: LiquidGlass(
          radius: radius,
          // Clear like the bar, with a further touch of magnification and its
          // own refracting rim, so the selected tab reads as a second lens
          // resting on the bar.
          blur: 0,
          zoom: 1.16,
          refract: 16,
          dispersion: 0.32,
          rim: 0.66,
          prism: 0.40,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: rr,
              color: tint,
              gradient: solid == null ? null : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: solid),
              border: Border.all(color: Colors.white.withValues(alpha: dark ? 0.26 : 0.92), width: 1),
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
    final fg = selected ? c.text : c.subtext;
    // The moving selector pill sits behind the tabs; each item only carries
    // its icon and label plus its accessibility semantics.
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
            Icon(tabIcon(id, selected: selected), size: 22, color: fg),
            const SizedBox(height: 2),
            Text(
              tabLabel(id),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: fg),
            ),
          ],
        ),
      ),
    );
  }
}
