import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'core/services.dart';
import 'downloads/link_handler.dart';
import 'music/mini_player.dart';
import 'platform/android_background.dart';
import 'platform/android_native.dart';
import 'platform/form_factor.dart';
import 'theme/ink_theme.dart';
import 'screens/onboarding_screen.dart';
import 'ui/phone_full_screen.dart';
import 'ui/setup_banner.dart';
import 'ui/shell.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Room for a few hundred covers, so scrolling back up doesn't load them again.
  PaintingBinding.instance.imageCache
    ..maximumSize = 2000
    ..maximumSizeBytes = 300 << 20;
  // A link opened from the browser while Ink is open goes to that Ink.
  await AndroidNative.init();
  if (onAndroid) {
    // Ink draws behind the status and navigation bars, which are light on its dark pages.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Color(0x00000000),
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Color(0x00000000),
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarContrastEnforced: false,
    ));
  }
  await handOffIfRunning(args);
  MediaKit.ensureInitialized();
  if (hasWindowChrome) {
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        title: 'Ink',
        size: Size(1360, 860),
        minimumSize: Size(960, 620),
        center: true,
        backgroundColor: Color(0xFF0A0D12),
        titleBarStyle: TitleBarStyle.hidden,
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }
  await App.init();
  startLinkInbox();
  if (onAndroid) {
    AndroidBackground(App.music, App.downloads);
    AndroidUpdates(App.appUpdater, idle: () => !App.music.playing && !App.downloads.items.any((i) => i.running) && !(_navigator.currentState?.canPop() ?? true));
  }
  runApp(const InkApp());
}

final _navigator = GlobalKey<NavigatorState>();

class InkApp extends StatefulWidget {
  const InkApp({super.key});
  @override
  State<InkApp> createState() => _InkAppState();
}

class _InkAppState extends State<InkApp> with WindowListener {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => keepPhoneUpright());
    if (hasWindowChrome) {
      windowManager.addListener(this);
      windowManager.setPreventClose(true);
    }
  }

  @override
  void dispose() {
    if (hasWindowChrome) windowManager.removeListener(this);
    super.dispose();
  }

  /// Flush pending writes and stop ink-bridge before the window goes away.
  @override
  Future<void> onWindowClose() async {
    await App.store.flush();
    await App.extensions.stopBridge();
    await App.engine.stop();
    await App.downloads.stop();
    // An update that finished downloading installs now, after Ink is gone.
    await App.appUpdater.onExit();
    await windowManager.destroy();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: App.settings,
      builder: (context, _) => MaterialApp(
        navigatorKey: _navigator,
        title: 'Ink',
        debugShowCheckedModeBanner: false,
        theme: buildInkTheme(InkType.look = InkLooks.byId(App.settings.look)),
        // The welcome screens until you finish them, then Ink itself.
        home: App.settings.onboarded ? const AppShell() : const OnboardingScreen(),
        // While the first-launch setup works in the background, a note at the bottom.
        builder: (context, child) => Stack(children: [
          child!,
          const SetupBanner(),
          // The mini player covers the (shrunk) window; Ink keeps running under it.
          ValueListenableBuilder(
            valueListenable: MiniPlayer.active,
            builder: (context, on, _) => on ? const Positioned.fill(child: MiniPlayerView()) : const SizedBox.shrink(),
          ),
        ]),
      ),
    );
  }
}


