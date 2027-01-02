import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_controller.dart';
import '../theme.dart';

/// Hosts the bottom tab bar as a real UIKit Liquid Glass view on iOS 26+,
/// styled like the Apple Books floating tab bar.
///
/// iOS 26 and newer draw the bar with `UIGlassEffect` (regular glass with a
/// faint neutral shade and a clear selected-tab pill), so it gets Apple's own
/// Liquid Glass material - refraction, lit edge and touch response - instead
/// of the Flutter shader approximation. On every other platform, on older
/// iOS, when Liquid Glass is turned off in Settings, or if the native side is
/// unavailable, [fallback] (the shader bar) is shown unchanged.
class NativeGlassTabBar extends StatefulWidget {
  final List<String> tabs;
  final String current;
  final ValueChanged<String> onSelect;
  final Widget fallback;
  final bool enabled;

  const NativeGlassTabBar({
    super.key,
    required this.tabs,
    required this.current,
    required this.onSelect,
    required this.fallback,
    this.enabled = true,
  });

  /// Matches the height of the Flutter bar so switching between the two never
  /// shifts the layout.
  static const double height = 62;

  @override
  State<NativeGlassTabBar> createState() => _NativeGlassTabBarState();
}

class _NativeGlassTabBarState extends State<NativeGlassTabBar> {
  static const MethodChannel _channel = MethodChannel('athena/native_glass');

  /// The native capability cannot change during a run, so the answer is kept
  /// for the whole session.
  static bool? _supported;

  bool _native = false;
  bool _queried = false;
  int? _viewId;
  String? _sentSignature;

  static bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static Future<bool> _checkSupported() async {
    final cached = _supported;
    if (cached != null) return cached;
    var ok = false;
    if (_isIOS) {
      try {
        ok = await _channel.invokeMethod<bool>('supported') ?? false;
      } on MissingPluginException {
        ok = false;
      } on PlatformException {
        ok = false;
      } catch (_) {
        ok = false;
      }
    }
    // Only a definite "yes" is cached as final; anything else would only
    // matter on iOS, where a missing native side must keep the shader bar.
    if (ok) _supported = true;
    return ok;
  }

  @override
  void initState() {
    super.initState();
    _ensureChecked();
  }

  @override
  void didUpdateWidget(covariant NativeGlassTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ensureChecked();
  }

  void _ensureChecked() {
    if (_queried || !widget.enabled || !_isIOS) return;
    _queried = true;
    _channel.setMethodCallHandler(_handleNativeCall);
    _checkSupported().then((ok) {
      if (mounted && ok && !_native) setState(() => _native = true);
    });
  }

  @override
  void dispose() {
    if (_isIOS) _channel.setMethodCallHandler(null);
    super.dispose();
  }

  /// The native bar reports taps and drags through [onSelect] as `{id: ...}`.
  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onSelect') {
      final args = call.arguments;
      final id = args is Map ? args['id'] : null;
      if (id is String && id != widget.current && widget.tabs.contains(id)) {
        widget.onSelect(id);
      }
    }
    return null;
  }

  Map<String, Object?> _params() {
    final c = context.lc;
    // Apple Books-style hierarchy: the selected tab takes the accent colour,
    // the others step back in a quieter ink.
    final idle = c.isDark ? c.text.withValues(alpha: 0.74) : c.text.withValues(alpha: 0.62);
    return <String, Object?>{
      'tabs': <Map<String, Object?>>[
        for (final id in widget.tabs) <String, Object?>{'id': id, 'label': tabLabel(id)},
      ],
      'selected': widget.current,
      'textColor': c.accent.toARGB32(),
      'subtextColor': idle.toARGB32(),
      'dark': c.isDark,
      'pureBlack': c.pureBlack,
    };
  }

  void _onCreated(int id) {
    _viewId = id;
    _sentSignature = null;
    if (mounted) _syncParams(_params());
  }

  /// Keeps the native bar in step with the selected tab and theme. Nothing is
  /// sent when the payload has not changed since the last update.
  void _syncParams(Map<String, Object?> params) {
    final id = _viewId;
    if (!mounted || id == null) return;
    final String signature;
    try {
      signature = jsonEncode(params);
    } catch (_) {
      return;
    }
    if (signature == _sentSignature) return;
    _sentSignature = signature;
    unawaited(_sendUpdate(id, params));
  }

  Future<void> _sendUpdate(int viewId, Map<String, Object?> params) async {
    try {
      await _channel.invokeMethod<void>('update', <String, Object?>{
        'viewId': viewId,
        ...params,
      });
    } catch (_) {
      // Keep showing the native bar; the current selection was already
      // applied on the Flutter side. A later change will simply retry.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || !_native) return widget.fallback;
    final params = _params();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncParams(params));
    return SizedBox(
      height: NativeGlassTabBar.height,
      width: double.infinity,
      child: UiKitView(
        viewType: 'athena/glass_tab_bar',
        creationParams: params,
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: _onCreated,
      ),
    );
  }
}
