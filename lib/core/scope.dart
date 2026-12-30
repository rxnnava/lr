import 'package:flutter/widgets.dart';

import 'app_controller.dart';
import 'playback.dart';

/// Provides the app state and playback controller to the widget tree.
class LumenScope extends InheritedWidget {
  final AppController app;
  final PlaybackController playback;

  const LumenScope({super.key, required this.app, required this.playback, required super.child});

  static LumenScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<LumenScope>();
    assert(scope != null, 'LumenScope is missing above this context.');
    return scope!;
  }

  @override
  bool updateShouldNotify(covariant LumenScope oldWidget) => true;
}
