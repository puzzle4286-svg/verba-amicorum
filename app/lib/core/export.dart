import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'letter.dart';
import 'storage.dart';

/// A cell that opens in a spreadsheet as text, never as a formula. Letters come from strangers,
/// so a message like `=HYPERLINK(...)` must not run when the file is opened in Excel or Sheets.
String _cell(String v) {
  final danger = v.isNotEmpty && '=+-@\t\r'.contains(v[0]);
  final text = danger ? "'$v" : v;
  return text.contains(RegExp(r'[",\n\r]')) ? '"${text.replaceAll('"', '""')}"' : text;
}

String _row(List<String> cells) => cells.map(_cell).join(',');

String _iso(DateTime d) => d.toUtc().toIso8601String();

/// One CSV with the settings, then every opened letter (newest first).
/// The private key, token and backup key are never included.
String buildExportCsv({required List<Letter> letters, required AppSettings settings, required DateTime now}) {
  final out = <String>[
    _row(['type', 'id', 'opened_at', 'received_at', 'author', 'message', 'setting', 'value']),
    _row(['export', '', _iso(now), '', '', '', '', '']),
    for (final e in {
      'appearance': settings.appearance.name,
      'accent': settings.accent.name,
      'style': settings.style.name,
      'letter_font': settings.letterFont.name,
      'letter_background': settings.letterBg.name,
      'check_for_updates': settings.autoUpdateCheck.toString(),
    }.entries)
      _row(['setting', '', '', '', '', '', e.key, e.value]),
    for (final l in letters)
      _row([
        'letter',
        '${l.id}',
        _iso(l.openedAt),
        _iso(l.receivedAt),
        l.content?.name ?? '',
        l.content?.message ?? '(could not be decrypted)',
        '',
        '',
      ]),
  ];
  return '﻿${out.join('\r\n')}\r\n'; // BOM so Excel reads the emoji and accents right
}

/// Saves the CSV to the Downloads folder (or the home folder) and returns the file.
Future<File> writeExport(String csv, {required DateTime now, Directory? dir}) async {
  final target =
      dir ?? await getDownloadsDirectory() ?? Directory(Platform.environment['HOME'] ?? Directory.current.path);
  await target.create(recursive: true);
  String two(int n) => n.toString().padLeft(2, '0');
  final name = 'postbox-export-${now.year}-${two(now.month)}-${two(now.day)}';
  var f = File('${target.path}/$name.csv');
  for (var i = 2; await f.exists(); i++) {
    f = File('${target.path}/$name-$i.csv'); // never overwrite an earlier export
  }
  await f.writeAsString(csv);
  return f;
}
