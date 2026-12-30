import 'package:flutter/widgets.dart';

/// Stand-in used outside a browser: hands over a token straight away.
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => widget.onToken('good-test-token'),
    );
  }

  /// Asks for a fresh token (a token works once).
  void reset() => widget.onToken('good-test-token');

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Moves the browser to [path] (a full page load, so links stay shareable).
void goTo(String path) {}
