import 'package:flutter/material.dart';

import 'site_api.dart';

/// `/admin`: the server owner's overview. The token is typed in and kept in memory only.
class AdminPage extends StatefulWidget {
  const AdminPage({super.key, required this.api, this.now});

  final SiteApi api;

  /// For tests.
  final DateTime Function()? now;

  @override
  State<AdminPage> createState() => _AdminPageState();
}

/// A mailbox not seen for this long counts as inactive.
const inactiveAfter = Duration(days: 14);

class _AdminPageState extends State<AdminPage> {
  final _token = TextEditingController();
  List<AdminMailbox>? _boxes;
  String? _error;
  bool _busy = false;

  DateTime get _now => (widget.now ?? DateTime.now)();

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final boxes = await widget.api.adminMailboxes(_token.text.trim());
      if (mounted) setState(() => _boxes = boxes);
    } on SiteException catch (e) {
      if (mounted) {
        setState(() {
          _boxes = null;
          _error = switch (e.status) {
            401 => 'That token is not right.',
            429 => 'Too many tries. Wait an hour.',
            404 => 'The overview is not switched on (no ADMIN_TOKEN on the server).',
            _ => 'Could not load. Try again.',
          };
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(AdminMailbox b) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this mailbox?'),
        content: Text(
          'Mailbox ${b.id.substring(0, 8)} and its ${b.letters.length} letters are deleted for good. '
          'Its owner\'s app stops working until they make a new mailbox.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await widget.api.adminDelete(_token.text.trim(), b.id);
      await _load();
    } on SiteException {
      if (mounted) setState(() => _error = 'Could not delete. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final boxes = _boxes;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Mailboxes', style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 4),
                Text(
                  'Only what the server holds: when each app last checked in, and letters as encrypted '
                  'text. Nobody but a mailbox owner can read its letters.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('admin-token'),
                        controller: _token,
                        obscureText: true,
                        onSubmitted: (_) => _load(),
                        decoration: const InputDecoration(labelText: 'Admin token'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(onPressed: _busy ? null : _load, child: Text(boxes == null ? 'Show' : 'Refresh')),
                  ],
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: scheme.error)),
                ],
                if (boxes != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    '${boxes.length} ${boxes.length == 1 ? 'mailbox' : 'mailboxes'}, '
                    '${boxes.where(_inactive).length} inactive',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 8),
                  for (final b in boxes) _BoxCard(box: b, now: _now, inactive: _inactive(b), onDelete: () => _delete(b)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _inactive(AdminMailbox b) => _now.difference(b.lastSeenAt ?? b.createdAt) > inactiveAfter;
}

String _ago(DateTime then, DateTime now) {
  final d = now.difference(then);
  if (d.inMinutes < 2) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} minutes ago';
  if (d.inDays < 1) return '${d.inHours} hours ago';
  return '${d.inDays} ${d.inDays == 1 ? 'day' : 'days'} ago';
}

class _BoxCard extends StatelessWidget {
  const _BoxCard({required this.box, required this.now, required this.inactive, required this.onDelete});

  final AdminMailbox box;
  final DateTime now;
  final bool inactive;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final seen = box.lastSeenAt == null ? 'never opened' : 'last seen ${_ago(box.lastSeenAt!, now)}';
    final unopened = box.letters.where((l) => l.openedAt == null).length;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ExpansionTile(
        shape: const Border(),
        title: Text('${box.id.substring(0, 8)} · $seen'),
        subtitle: Text(
          '${inactive ? 'Inactive · ' : ''}${box.paused ? 'paused · ' : ''}created ${_ago(box.createdAt, now)} · '
          '${box.letters.length} ${box.letters.length == 1 ? 'letter' : 'letters'} ($unopened not shown yet)',
          style: TextStyle(color: inactive ? scheme.error : scheme.onSurfaceVariant),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (box.letters.isEmpty) const Text('No letters held.'),
          for (final l in box.letters)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                'arrived ${_ago(l.receivedAt, now)}${l.openedAt == null ? '' : ', shown ${_ago(l.openedAt!, now)}'}\n${l.encrypted}',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete mailbox'),
            ),
          ),
        ],
      ),
    );
  }
}
