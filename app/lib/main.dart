import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';

import 'core/controller.dart';
import 'core/storage.dart';
import 'theme/app_theme.dart';
import 'ui/home_shell.dart';
import 'ui/setup_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = AppController(FileStorage());
  await controller.init();
  runApp(PostboxApp(controller: controller));
}

class PostboxApp extends StatelessWidget {
  const PostboxApp({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final s = controller.settings;
        final filter = styleFilter(s.style);
        return MaterialApp(
          title: 'Postbox',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(s.appearance, s.accent, style: s.style),
          scrollBehavior: const MaterialScrollBehavior().copyWith(
            overscroll: false,
            dragDevices: PointerDeviceKind.values.toSet(),
          ),
          builder: filter == null
              ? null
              : (context, child) => ColorFiltered(colorFilter: filter, child: child),
          home: controller.account == null
              ? SetupScreen(controller: controller)
              : HomeShell(controller: controller),
        );
      },
    );
  }
}
