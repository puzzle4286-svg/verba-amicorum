import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

int _views = 0;

Future<void>? _script;

/// Loads Cloudflare's Turnstile script once.
Future<void> _loadScript() => _script ??= () {
  if (globalContext.has('turnstile')) return Future<void>.value();
  final done = Completer<void>();
  final s = web.document.createElement('script') as web.HTMLScriptElement
    ..src =
        'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit'
    ..async = true;
  s.onload = ((web.Event _) => done.complete()).toJS;
  s.onerror = ((web.Event _) => done.completeError(
    StateError('turnstile failed to load'),
  )).toJS;
  web.document.head!.append(s);
  return done.future.timeout(const Duration(seconds: 20));
}();

/// Cloudflare Turnstile, drawn into a page element that sits on top of the Flutter canvas.
class TurnstileBox extends StatefulWidget {
  const TurnstileBox({
    super.key,
    required this.siteKey,
    required this.dark,
    required this.onToken,
  });

  final String siteKey;
  final bool dark;

  /// A token when the check passes; null when it expired or failed.
  final ValueChanged<String?> onToken;

  @override
  State<TurnstileBox> createState() => TurnstileBoxState();
}

class TurnstileBoxState extends State<TurnstileBox> {
  final _viewType = 'turnstile-${_views++}';
  final _div = web.document.createElement('div') as web.HTMLDivElement;
  JSAny? _widgetId;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int _) => _div);
    unawaited(_render());
  }

  Future<void> _render() async {
    try {
      await _loadScript();
      final ts = globalContext.getProperty<JSObject>('turnstile'.toJS);
      final opts = JSObject()
        ..['sitekey'] = widget.siteKey.toJS
        ..['theme'] = (widget.dark ? 'dark' : 'light').toJS
        ..['callback'] = ((JSString t) => widget.onToken(t.toDart)).toJS
        ..['expired-callback'] = (() => widget.onToken(null)).toJS
        ..['error-callback'] = (() {
          widget.onToken(null);
          if (mounted) setState(() => _failed = true);
        }).toJS;
      _widgetId = ts.callMethod<JSAny?>('render'.toJS, _div, opts);
    } on Object {
      widget.onToken(null);
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Asks for a fresh token (a token works once).
  void reset() {
    widget.onToken(null);
    final id = _widgetId;
    if (id == null) return;
    globalContext
        .getProperty<JSObject>('turnstile'.toJS)
        .callMethod<JSAny?>('reset'.toJS, id);
  }

  @override
  void dispose() {
    final id = _widgetId;
    if (id != null) {
      globalContext
          .getProperty<JSObject>('turnstile'.toJS)
          .callMethod<JSAny?>('remove'.toJS, id);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Text(
        "The human check didn't load. Reload the page.",
        style: TextStyle(color: DefaultTextStyle.of(context).style.color),
      );
    }
    return SizedBox(height: 70, child: HtmlElementView(viewType: _viewType));
  }
}

/// Moves the browser to [path] (a full page load, so links stay shareable).
void goTo(String path) => web.window.location.assign(path);
