import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' as ui show AppExitResponse;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';

import 'core/controller.dart';
import 'core/demo.dart';
import 'core/profile.dart';
import 'core/updater.dart';
import 'platform/app_icon.dart';
import 'core/widget_sync.dart';
import 'core/storage.dart';
import 'theme/app_theme.dart';
import 'ui/home_shell.dart';
import 'ui/setup_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final AppController controller;
  if (isDevProfile) {
    // Dev app: separate data file, offline demo mailbox, fresh sample letters each start.
    final storage = FileStorage(fileName: 'verba-amicorum-dev.json');
    final old = await storage.load();
    await storage.save(await demoData(old.settings, DateTime.now()));
    controller = AppController(storage, httpClient: demoClient());
  } else {
    // Linux updates itself. Android only shows a banner that opens the new APK for the person to install.
    controller = AppController(
      FileStorage(),
      updater: Platform.isLinux || Platform.isAndroid ? Updater() : null,
    );
  }
  await controller.init();
  // The launcher icon follows the Style setting (Android applies it when the app is closed).
  if (Platform.isAndroid) {
    syncAppIconWithStyle(controller, () => controller.settings.style.name);
  } else if (LinuxAppIconService.find() case final linux?) {
    appIconService = linux;
    syncAppIconWithStyle(controller, () => controller.settings.style.name);
  }
  if (!isDevProfile && Platform.isAndroid) {
    WidgetPusher(controller);
    unawaited(scheduleWidgetRefresh());
  }
  // When the window is closed, tell the server about a changed look before quitting (a few seconds at most).
  AppLifecycleListener(
    onExitRequested: () async {
      await controller.syncLook().timeout(
        const Duration(seconds: 4),
        onTimeout: () {},
      );
      return ui.AppExitResponse.exit;
    },
    // On a phone the app is never "closed": tell the server about a changed look when it goes to the
    // background, and pick up new letters (and a new day) when it comes back.
    onHide: () => unawaited(controller.syncLook()),
    onResume: () => unawaited(controller.refresh()),
  );
  runApp(VerbaApp(controller: controller));
}

class VerbaApp extends StatelessWidget {
  const VerbaApp({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final s = controller.settings;
        final filter = styleFilter(s.style);
        return MaterialApp(
          title: isDevProfile ? 'Verba Amicorum Dev' : 'Verba Amicorum',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(s.appearance, s.accent, style: s.style),
          scrollBehavior: const MaterialScrollBehavior().copyWith(
            overscroll: false,
            dragDevices: PointerDeviceKind.values.toSet(),
          ),
          builder: filter == null
              ? null
              : (context, child) =>
                    ColorFiltered(colorFilter: filter, child: child),
          home: controller.account == null
              ? SetupScreen(controller: controller)
              : HomeShell(controller: controller),
        );
      },
    );
  }
}
