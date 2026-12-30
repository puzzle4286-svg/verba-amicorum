import 'package:flutter/material.dart';

import '../core/crypto.dart';
import '../theme/app_theme.dart';
import '../theme/letter_style.dart';
import 'admin_page.dart';
import 'site_api.dart';
import 'turnstile.dart';

final _mailboxPath = RegExp(r'^/m/([a-z0-9]{6,32})/?$');

/// Codes are typed by people: ignore case, dashes and spaces.
String normalizeCode(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// The sending website. `/` asks for a code; `/m/<code>` is that person's mailbox, shown in their look.
class SendApp extends StatefulWidget {
  const SendApp({
    super.key,
    required this.path,
    required this.api,
    this.navigate = goTo,
  });

  final String path;
  final SiteApi api;

  /// Opens another page of the site.
  final void Function(String path) navigate;

  @override
  State<SendApp> createState() => _SendAppState();
}

class _SendAppState extends State<SendApp> {
  // Until a mailbox says otherwise, the same look as the app's defaults.
  SiteLook _look = const SiteLook();

  @override
  Widget build(BuildContext context) {
    final id = _mailboxPath.firstMatch(widget.path)?.group(1);
    final base = buildTheme(_look.appearance, _look.accent);
    return MaterialApp(
      title: 'Verba Amicorum',
      debugShowCheckedModeBanner: false,
      // Lato is bundled, so the page never needs a font from another site.
      theme: base.copyWith(textTheme: base.textTheme.apply(fontFamily: 'Lato')),
      // Naming the route after the address keeps the address as it is (a code in the URL survives a reload).
      initialRoute: widget.path,
      onGenerateRoute: (settings) => PageRouteBuilder<void>(
        settings: settings,
        pageBuilder: (_, _, _) => widget.path == '/admin'
            ? AdminPage(api: widget.api)
            : id == null
            ? _Frame(
                look: _look,
                child: _Landing(look: _look, navigate: widget.navigate),
              )
            : _MailboxPage(
                id: id,
                api: widget.api,
                look: _look,
                navigate: widget.navigate,
                onLook: (l) => setState(() => _look = l),
              ),
      ),
    );
  }
}

// ---- Building blocks --------------------------------------------------------

/// Page background, the name and the tagline. The recipient's font is used for both.
class _Frame extends StatelessWidget {
  const _Frame({required this.look, required this.child});

  final SiteLook look;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 40, 16, 40),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      'Verba Amicorum',
                      textAlign: TextAlign.center,
                      style: text.headlineMedium?.copyWith(
                        color: scheme.primary,
                        fontFamily: look.font.family,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Words from friends.',
                    textAlign: TextAlign.center,
                    style: text.titleMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFamily: look.font.family,
                    ),
                  ),
                  const SizedBox(height: 28),
                  child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A sheet of the owner's chosen paper, text in their chosen font.
class _Paper extends StatelessWidget {
  const _Paper({required this.look, required this.child});

  final SiteLook look;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: StyledSurface(
        bg: look.bg,
        radius: 16,
        padding: const EdgeInsets.all(22),
        child: DefaultTextStyle.merge(
          style: TextStyle(
            fontFamily: look.font.family,
            color: look.bg.ink,
            fontSize: 18,
            height: 1.4,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// A text field that looks written on the paper.
class _PaperField extends StatelessWidget {
  const _PaperField({
    required this.look,
    required this.controller,
    required this.label,
    this.hint,
    this.maxLength,
    this.maxLines = 1,
    this.onChanged,
    this.onSubmitted,
    this.capitalization = TextCapitalization.sentences,
    this.letterSpacing,
    this.inputKey,
  });

  final SiteLook look;
  final TextEditingController controller;
  final String label;
  final String? hint;
  final int? maxLength;
  final int maxLines;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextCapitalization capitalization;
  final double? letterSpacing;
  final Key? inputKey;

  @override
  Widget build(BuildContext context) {
    final ink = look.bg.ink, soft = look.bg.inkSoft;
    final line = UnderlineInputBorder(
      borderSide: BorderSide(color: ink.withValues(alpha: 0.35)),
    );
    return Theme(
      data: Theme.of(context).copyWith(
        textSelectionTheme: TextSelectionThemeData(
          cursorColor: ink,
          selectionColor: ink.withValues(alpha: 0.25),
          selectionHandleColor: ink,
        ),
      ),
      child: TextField(
        key: inputKey,
        controller: controller,
        maxLength: maxLength,
        minLines: maxLines,
        maxLines: maxLines,
        textCapitalization: capitalization,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        cursorColor: ink,
        style: TextStyle(
          fontFamily: look.font.family,
          color: ink,
          fontSize: 21,
          height: 1.35,
          letterSpacing: letterSpacing,
        ),
        decoration: InputDecoration(
          labelText: label,
          floatingLabelBehavior: FloatingLabelBehavior.always,
          hintText: hint,
          labelStyle: TextStyle(fontFamily: 'Lato', color: soft, fontSize: 15),
          floatingLabelStyle: TextStyle(
            fontFamily: 'Lato',
            color: soft,
            fontSize: 15,
          ),
          hintStyle: TextStyle(
            fontFamily: look.font.family,
            color: ink.withValues(alpha: 0.45),
            fontSize: 21,
          ),
          enabledBorder: line,
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: ink, width: 2),
          ),
          border: line,
          filled: false,
          contentPadding: const EdgeInsets.only(top: 18, bottom: 8),
          counterStyle: TextStyle(
            fontFamily: 'Lato',
            color: soft,
            fontSize: 12,
          ),
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({
    required this.look,
    required this.title,
    required this.body,
    this.action,
  });

  final SiteLook look;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return _Paper(
      look: look,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(body, style: TextStyle(color: look.bg.inkSoft)),
          if (action != null) ...[const SizedBox(height: 12), action!],
        ],
      ),
    );
  }
}

// ---- Home: type a recipient's code -------------------------------------------

class _Landing extends StatefulWidget {
  const _Landing({required this.look, required this.navigate});

  final SiteLook look;
  final void Function(String path) navigate;

  @override
  State<_Landing> createState() => _LandingState();
}

class _LandingState extends State<_Landing> {
  final _code = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _go([String? _]) {
    final code = normalizeCode(_code.text);
    if (code.length < 6) {
      setState(() => _error = 'That code looks too short.');
      return;
    }
    widget.navigate('/m/$code');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "Leave a short letter in a friend's private mailbox. Enter their code.",
          textAlign: TextAlign.center,
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        _Paper(
          look: widget.look,
          child: _PaperField(
            look: widget.look,
            inputKey: const Key('code'),
            controller: _code,
            label: "Recipient's code",
            hint: 'ABCD-EFGH-JKMN',
            maxLength: 20,
            capitalization: TextCapitalization.characters,
            letterSpacing: 2,
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: _go,
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(
            _error!,
            style: TextStyle(color: scheme.error),
            textAlign: TextAlign.center,
          ),
        ],
        const SizedBox(height: 20),
        FilledButton(onPressed: _go, child: const Text('Continue')),
        const SizedBox(height: 16),
        Text(
          'Ask the person for their code or link.',
          textAlign: TextAlign.center,
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

// ---- A mailbox: write a letter ---------------------------------------------

enum _Phase { loading, missing, paused, full, writing, sent, failed }

class _MailboxPage extends StatefulWidget {
  const _MailboxPage({
    required this.id,
    required this.api,
    required this.look,
    required this.navigate,
    required this.onLook,
  });

  final String id;
  final SiteApi api;
  final SiteLook look;
  final void Function(String path) navigate;
  final ValueChanged<SiteLook> onLook;

  @override
  State<_MailboxPage> createState() => _MailboxPageState();
}

class _MailboxPageState extends State<_MailboxPage> {
  final _message = TextEditingController();
  final _name = TextEditingController();
  final _check = GlobalKey<TurnstileBoxState>();

  _Phase _phase = _Phase.loading;
  MailboxInfo? _info;
  DateTime? _resetsAt;
  String? _token;
  bool _sending = false;
  String? _error;
  int _left = 0;
  String _sentMessage = '';
  String _sentName = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _message.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final info = await widget.api.info(widget.id);
      if (!mounted) return;
      widget.onLook(info.look);
      setState(() {
        _info = info;
        _resetsAt = info.resetsAt;
        _phase = info.paused
            ? _Phase.paused
            : (info.full ? _Phase.full : _Phase.writing);
      });
    } on SiteException catch (e) {
      if (!mounted) return;
      setState(
        () => _phase = e.status == 404 || e.status == 429
            ? _Phase.missing
            : _Phase.failed,
      );
    }
  }

  bool get _canSend =>
      !_sending && _token != null && _message.text.trim().isNotEmpty;

  Future<void> _send() async {
    final info = _info!;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final letter = await LetterCrypto.encrypt(
        recipientPublicKey: b64Decode(info.publicKey),
        message: _message.text,
        name: _name.text,
      );
      await widget.api.send(widget.id, letter, _token!);
      if (!mounted) return;
      setState(() {
        _sentMessage = _message.text.trim();
        _sentName = _name.text;
        _left = info.capacity - info.count - 1;
        _phase = _Phase.sent;
      });
    } on SiteException catch (e) {
      if (!mounted) return;
      switch (e.code) {
        case 'mailbox_full':
          final r = e.body['resetsAt'];
          setState(() {
            _resetsAt = r is String
                ? DateTime.tryParse(r)?.toLocal()
                : _resetsAt;
            _phase = _Phase.full;
          });
          return;
        case 'mailbox_paused':
          setState(() => _phase = _Phase.paused);
          return;
        case 'rate_limited':
          _error =
              "You've sent a lot of letters in the last hour. Try again later.";
        case 'bad_captcha':
          _error = 'The human check failed. Try again.';
        default:
          _error = 'Could not send the letter. Try again.';
      }
      _token = null;
      _check.currentState?.reset(); // a token works once
    } on Object {
      if (!mounted) return;
      _error = 'Could not send the letter. Try again.';
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    final scheme = Theme.of(context).colorScheme;
    return _Frame(
      look: look,
      child: switch (_phase) {
        _Phase.loading => Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: Text(
              'Opening mailbox…',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
        ),
        _Phase.missing => _Note(
          look: look,
          title: 'Code not found',
          body:
              'Check the code and try again. It may have been replaced by its owner.',
          action: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: look.bg.ink,
              padding: EdgeInsets.zero,
            ),
            onPressed: () => widget.navigate('/'),
            child: const Text('Enter another code'),
          ),
        ),
        _Phase.failed => _Note(
          look: look,
          title: 'Something went wrong',
          body: 'Try again later.',
        ),
        _Phase.paused => _Note(
          look: look,
          title: 'Not taking letters right now',
          body: 'The owner has paused this mailbox. Try again later.',
        ),
        _Phase.full => _Note(
          look: look,
          title: 'This mailbox is full',
          body:
              'It has all the letters it takes this week. Come back on Monday to send another letter'
              '${_resetsAt == null ? '' : ' (${_dayName(_resetsAt!)})'}. '
              'Each mailbox takes a limited number of letters so the owner can read them one a day.',
        ),
        _Phase.sent => _sentView(context),
        _Phase.writing => _form(context),
      },
    );
  }

  /// The letter as the owner will see it, then what happens next.
  Widget _sentView(BuildContext context) {
    final look = widget.look;
    final scheme = Theme.of(context).colorScheme;
    final family = look.font.family;
    final name = _sentName.trim().isEmpty ? 'Anonymous' : _sentName.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Letter sent',
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(color: scheme.onSurface),
        ),
        const SizedBox(height: 16),
        _Paper(
          look: look,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                _sentMessage,
                style: TextStyle(
                  fontFamily: family,
                  fontSize: 26,
                  height: 1.25,
                  color: look.bg.ink,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'from $name',
                style: TextStyle(
                  fontFamily: family,
                  fontSize: 19,
                  color: look.bg.inkSoft,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'It was encrypted on your device. Only the owner can read it, one letter a day. '
          '${_left > 0 ? 'This mailbox can take $_left more ${_left == 1 ? 'letter' : 'letters'} this week.' : 'That was the last letter it takes this week. Come back on Monday to send another letter.'}',
          textAlign: TextAlign.center,
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        if (_left > 0) ...[
          FilledButton(
            onPressed: () => setState(() {
              _message.clear();
              _token = null;
              _error = null;
              _info = _info!.afterOne();
              _phase = _Phase.writing;
            }),
            child: const Text('Write another letter to this person'),
          ),
          const SizedBox(height: 8),
        ],
        _left > 0
            ? OutlinedButton(
                onPressed: () => widget.navigate('/'),
                child: const Text('Write to someone else'),
              )
            : FilledButton(
                onPressed: () => widget.navigate('/'),
                child: const Text('Write to someone else'),
              ),
      ],
    );
  }

  Widget _form(BuildContext context) {
    final look = widget.look;
    final info = _info!;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Leave a short letter. It is encrypted in your browser and only the owner of this mailbox can read it.',
          textAlign: TextAlign.center,
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Letters this week',
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: scheme.onSurface,
              ),
            ),
            Text(
              '${info.count} of ${info.capacity}',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: (info.count / info.capacity).clamp(0.0, 1.0),
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
          backgroundColor: scheme.surfaceContainerHigh,
          color: scheme.primary,
        ),
        const SizedBox(height: 20),
        _Paper(
          look: look,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PaperField(
                look: look,
                inputKey: const Key('message'),
                controller: _message,
                label: 'Your message',
                hint: 'Say something nice',
                maxLength: LetterCrypto.maxMessage,
                maxLines: 3,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              _PaperField(
                look: look,
                inputKey: const Key('name'),
                controller: _name,
                label: 'Your name (optional)',
                hint: 'e.g. Sam',
                maxLength: LetterCrypto.maxName,
                capitalization: TextCapitalization.words,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (info.turnstileSiteKey != null)
          Center(
            child: SizedBox(
              width: 300,
              child: TurnstileBox(
                key: _check,
                siteKey: info.turnstileSiteKey!,
                dark: look.appearance != AppearanceMode.light,
                onToken: (t) => setState(() => _token = t),
              ),
            ),
          ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            style: TextStyle(color: scheme.error),
            textAlign: TextAlign.center,
          ),
        ],
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _canSend ? _send : null,
          child: const Text('Send letter'),
        ),
        if (_sending) ...[
          const SizedBox(height: 12),
          Text(
            'Locking and sending your letter…',
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

String _dayName(DateTime d) {
  const days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${days[d.weekday - 1]}, ${months[d.month - 1]} ${d.day}';
}
