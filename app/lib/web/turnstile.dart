// The human check. In a browser it is Cloudflare Turnstile; everywhere else (tests) it passes at once.
export 'turnstile_stub.dart' if (dart.library.js_interop) 'turnstile_web.dart';
