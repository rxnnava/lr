import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/app_controller.dart';
import 'core/playback.dart';
import 'core/scope.dart';
import 'screens/root_shell.dart';
import 'theme.dart';
import 'widgets/glass.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = AppController();
  await controller.load();
  runApp(LumenApp(controller: controller));
}

class LumenApp extends StatefulWidget {
  final AppController controller;
  final PlaybackController? playback;

  const LumenApp({super.key, required this.controller, this.playback});

  @override
  State<LumenApp> createState() => _LumenAppState();
}

class _LumenAppState extends State<LumenApp> with WidgetsBindingObserver {
  late final PlaybackController _playback;
  late final bool _ownsPlayback;

  @override
  void initState() {
    super.initState();
    _ownsPlayback = widget.playback == null;
    _playback = widget.playback ?? PlaybackController();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive || state == AppLifecycleState.detached) {
      widget.controller.flush();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.flush();
    if (_ownsPlayback) _playback.dispose();
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.controller, _playback]),
      builder: (context, _) {
        final app = widget.controller;
        return LumenScope(
          app: app,
          playback: _playback,
          child: MaterialApp(
            title: 'Athena',
            debugShowCheckedModeBanner: false,
            theme: buildLumenTheme(Brightness.light, accent: app.accentColorValue, glass: app.liquidGlass),
            darkTheme: buildLumenTheme(Brightness.dark, accent: app.accentColorValue, pureBlack: app.themeMode == 'black', glass: app.liquidGlass),
            themeMode: app.materialThemeMode,
            home: const RootShell(),
            builder: (context, child) {
              final dark = Theme.of(context).brightness == Brightness.dark;
              final overlay = (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
              );
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: overlay,
                child: DefaultTextStyle.merge(
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        decoration: TextDecoration.none,
                        decorationColor: Colors.transparent,
                      ) ??
                      const TextStyle(decoration: TextDecoration.none, decorationColor: Colors.transparent),
                  child: AuroraBackground(child: child ?? const SizedBox.shrink()),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
