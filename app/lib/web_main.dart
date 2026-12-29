// The sending website. Build with:  flutter build web -t lib/web_main.dart
import 'package:flutter/material.dart';
import 'package:flutter_web_plugins/url_strategy.dart';

import 'web/send_app.dart';
import 'web/site_api.dart';

void main() {
  usePathUrlStrategy();
  runApp(SendApp(path: Uri.base.path, api: SiteApi(Uri.base.origin)));
}
