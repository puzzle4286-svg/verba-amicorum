import 'package:flutter/material.dart';

import '../core/controller.dart';
import 'common.dart';
import 'today_screen.dart';

/// Default server baked in at build time: `--dart-define=VERBA_SERVER=https://…`.
const defaultServer = String.fromEnvironment('VERBA_SERVER');

/// First run: pick a server, create a mailbox (or restore one).
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _server = TextEditingController(text: defaultServer);
  final _invite = TextEditingController();

  /// Whether the server field is shown: always when the build has no built-in server.
  bool _ownServer = defaultServer.isEmpty;

  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
  }

  @override
  void dispose() {
    c.removeListener(_onChange);
    _server.dispose();
    _invite.dispose();
    super.dispose();
  }

  void _onChange() {
    if (mounted) {
      showPendingError(context, c);
      setState(() {});
    }
  }

  Future<void> _restore() async {
    final field = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Restore from backup key'),
        content: TextField(
          controller: field,
          autofocus: true,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            labelText: 'Backup key',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, field.text),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    field.dispose();
    if (code != null && code.trim().isNotEmpty) await c.restore(code);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      bottomNavigationBar: UpdateBar(controller: c),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Verba Amicorum',
                    style: text.headlineSmall?.copyWith(color: scheme.primary),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Get a private code and link. People can leave you a short letter, '
                    'and you open one letter a day.',
                    style: text.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 24),
                  // A build that knows its server doesn't ask; the field is one tap away.
                  if (_ownServer) ...[
                    TextField(
                      controller: _server,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: 'Server',
                        hintText: 'e.g. https://verba-amicorum.you.workers.dev',
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  TextField(
                    controller: _invite,
                    textCapitalization: TextCapitalization.characters,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: 'Invite code',
                      hintText: 'e.g. ABCD-EFGH-JKMN',
                      helperText:
                          'One-time code from whoever runs the server. It works once.',
                    ),
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: c.busy
                        ? null
                        : () => c.createMailbox(
                            _server.text,
                            inviteCode: _invite.text,
                          ),
                    child: c.busy
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Create my mailbox'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: c.busy ? null : _restore,
                    child: const Text('Restore from backup key'),
                  ),
                  if (!_ownServer) ...[
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () => setState(() => _ownServer = true),
                      child: const Text('Use a different server'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
