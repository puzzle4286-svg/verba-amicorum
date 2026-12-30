import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
  List<AdminInvite> _invites = const [];
  final _count = TextEditingController(text: '1');
  final _days = TextEditingController(text: '30');
  String? _error;
  bool _busy = false;

  DateTime get _now => (widget.now ?? DateTime.now)();

  @override
  void dispose() {
    _token.dispose();
    _count.dispose();
    _days.dispose();
    super.dispose();
  }

  /// Loads the lists, and tells the browser this was a login so it can offer to save the token.
  Future<void> _submit() async {
    await _load();
    TextInput.finishAutofillContext(shouldSave: _boxes != null);
  }

  Future<void> _load() async {
    if (_busy) return;
    _busy = true; // not in setState: the button must not change while loading
    setState(() => _error = null);
    try {
      final boxes = await widget.api.adminMailboxes(_token.text.trim());
      final invites = await widget.api.adminInvites(_token.text.trim());
      if (mounted) {
        setState(() {
          _boxes = boxes;
          _invites = invites;
        });
      }
    } on SiteException catch (e) {
      if (mounted) {
        setState(() {
          _boxes = null;
          _error = switch (e.status) {
            401 => 'That token is not right.',
            429 => 'Too many tries. Wait an hour.',
            404 =>
              'The overview is not switched on (no ADMIN_TOKEN on the server).',
            _ => 'Could not load. Try again.',
          };
        });
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _createInvites() async {
    final count = int.tryParse(_count.text.trim()) ?? 0;
    final days = int.tryParse(_days.text.trim()) ?? 0;
    if (count < 1 || count > 50 || days < 1 || days > 365) {
      setState(() => _error = 'Codes: 1 to 50. Days: 1 to 365.');
      return;
    }
    try {
      await widget.api.adminCreateInvites(
        _token.text.trim(),
        count: count,
        days: days,
      );
      await _load();
    } on SiteException {
      if (mounted) setState(() => _error = 'Could not make codes. Try again.');
    }
  }

  Future<void> _setGiven(AdminInvite i, bool given) async {
    try {
      await widget.api.adminSetGivenOut(_token.text.trim(), i.id, given);
      await _load();
    } on SiteException {
      if (mounted) setState(() => _error = 'Could not save. Try again.');
    }
  }

  Future<void> _deleteInvite(AdminInvite i) async {
    try {
      await widget.api.adminDeleteInvite(_token.text.trim(), i.id);
      await _load();
    } on SiteException {
      if (mounted) setState(() => _error = 'Could not delete. Try again.');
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
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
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
                Text('Admin', style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 4),
                Text(
                  'Only what the server holds: when each app last checked in, and letters as encrypted '
                  'text. Nobody but a mailbox owner can read its letters.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                AutofillGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        key: const Key('admin-token'),
                        controller: _token,
                        obscureText: true,
                        autofillHints: const [AutofillHints.password],
                        onSubmitted: (_) => _submit(),
                        decoration: const InputDecoration(
                          labelText: 'Admin token',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 52,
                        child: FilledButton(
                          onPressed: _submit,
                          child: Text(boxes == null ? 'Show' : 'Refresh'),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: scheme.error)),
                ],
                if (boxes != null) ...[
                  const SizedBox(height: 24),
                  Text(
                    'Invite codes',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Each code lets one person create one mailbox. Mark a code as given out once you hand it over.',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('invite-count'),
                          controller: _count,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Codes',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          key: const Key('invite-days'),
                          controller: _days,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Valid days',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 52,
                    child: FilledButton(
                      onPressed: _createInvites,
                      child: const Text('Create'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_invites.isEmpty)
                    Text(
                      'No codes yet.',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  for (final i in _sortedInvites)
                    _InviteRow(
                      invite: i,
                      now: _now,
                      onGiven: (v) => _setGiven(i, v),
                      onDelete: () => _deleteInvite(i),
                    ),
                  const SizedBox(height: 24),
                  Text(
                    'Mailboxes',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${boxes.length} ${boxes.length == 1 ? 'mailbox' : 'mailboxes'}, '
                    '${boxes.where(_inactive).length} inactive',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 8),
                  for (final b in boxes)
                    _BoxCard(
                      box: b,
                      now: _now,
                      inactive: _inactive(b),
                      onDelete: () => _delete(b),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Codes you can still give out first, then used ones, newest first within each.
  List<AdminInvite> get _sortedInvites {
    int rank(AdminInvite i) =>
        i.usedAt != null ? 2 : (i.expiresAt.isBefore(_now) ? 1 : 0);
    return [..._invites.where((i) => i.usedAt == null)]..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : b.id.compareTo(a.id);
    });
  }

  bool _inactive(AdminMailbox b) =>
      _now.difference(b.lastSeenAt ?? b.createdAt) > inactiveAfter;
}

String _ago(DateTime then, DateTime now) {
  final d = now.difference(then);
  if (d.inMinutes < 2) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} minutes ago';
  if (d.inDays < 1) return '${d.inHours} hours ago';
  return '${d.inDays} ${d.inDays == 1 ? 'day' : 'days'} ago';
}

class _BoxCard extends StatelessWidget {
  const _BoxCard({
    required this.box,
    required this.now,
    required this.inactive,
    required this.onDelete,
  });

  final AdminMailbox box;
  final DateTime now;
  final bool inactive;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final seen = box.lastSeenAt == null
        ? 'never opened'
        : 'last seen ${_ago(box.lastSeenAt!, now)}';
    final unopened = box.letters.where((l) => l.openedAt == null).length;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ExpansionTile(
        shape: const Border(),
        title: Text('${box.id.substring(0, 8)} · $seen'),
        subtitle: Text(
          '${inactive ? 'Inactive · ' : ''}${box.paused ? 'paused · ' : ''}created ${_ago(box.createdAt, now)} · '
          '${box.letters.length} ${box.letters.length == 1 ? 'letter' : 'letters'} ($unopened not shown yet)',
          style: TextStyle(
            color: inactive ? scheme.error : scheme.onSurfaceVariant,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (box.letters.isEmpty) const Text('No letters held.'),
          for (final l in box.letters)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                'arrived ${_ago(l.receivedAt, now)}${l.openedAt == null ? '' : ', shown ${_ago(l.openedAt!, now)}'}\n${l.encrypted}',
                style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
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

String _date(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} '
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

class _InviteRow extends StatelessWidget {
  const _InviteRow({
    required this.invite,
    required this.now,
    required this.onGiven,
    required this.onDelete,
  });

  final AdminInvite invite;
  final DateTime now;
  final ValueChanged<bool> onGiven;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final used = invite.usedAt != null;
    final expired = !used && invite.expiresAt.isBefore(now);
    final status = used
        ? 'Activated ${_date(invite.usedAt!)}'
        : expired
        ? 'Expired ${_date(invite.expiresAt)}'
        : 'Not used yet · valid until ${_date(invite.expiresAt)}';
    final code = invite.code;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (code != null)
              SelectableText(
                code,
                style: const TextStyle(
                  fontSize: 22,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w600,
                ),
              )
            else
              Text(
                used ? 'Used' : 'Made before codes were kept',
                style: TextStyle(fontSize: 18, color: scheme.onSurfaceVariant),
              ),
            const SizedBox(height: 2),
            Text(
              status,
              style: TextStyle(
                fontSize: 15,
                color: used ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
            if (!used || code != null) const SizedBox(height: 4),
            if (!used)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Given out',
                      style: TextStyle(
                        fontSize: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Switch(value: invite.givenOut, onChanged: onGiven),
                ],
              )
            else if (invite.givenOut)
              Text(
                'Given out',
                style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
              ),
            if (code != null || !used)
              Row(
                children: [
                  if (code != null)
                    TextButton.icon(
                      onPressed: () =>
                          Clipboard.setData(ClipboardData(text: code)),
                      icon: const Icon(Icons.copy),
                      label: const Text('Copy'),
                    ),
                  const Spacer(),
                  // An activated code is only a record; deleting it would change nothing.
                  if (!used)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.error,
                      ),
                      onPressed: onDelete,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Delete code'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
