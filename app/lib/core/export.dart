import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'crypto.dart';
import 'letter.dart';
import 'storage.dart';

/// Starts (after any quotes) with a character a spreadsheet would treat as a formula.
final _formulaStart = RegExp("^'*[=+\\-@\\t\\r]");

/// A cell that opens in a spreadsheet as text, never as a formula. Letters come from strangers,
/// so a message like `=HYPERLINK(...)` must not run when the file is opened in Excel or Sheets.
String _cell(String v) {
  // The extra quote is added to such a cell, and import removes exactly one, so text round-trips.
  final text = _formulaStart.hasMatch(v) ? "'$v" : v;
  return text.contains(RegExp(r'[",\n\r]'))
      ? '"${text.replaceAll('"', '""')}"'
      : text;
}

String _row(List<String> cells) => cells.map(_cell).join(',');

String _iso(DateTime d) => d.toUtc().toIso8601String();

/// One CSV with the settings, then every opened letter (newest first). Letters not opened yet are
/// not included: they are still on the server, or come with the next download.
/// The private key, token and backup key are never included.
String buildExportCsv({
  required List<Letter> letters,
  required AppSettings settings,
  required DateTime now,
}) {
  final out = <String>[
    _row([
      'type',
      'id',
      'opened_at',
      'received_at',
      'author',
      'message',
      'setting',
      'value',
    ]),
    _row(['export', '', _iso(now), '', '', '', '', '']),
    for (final e in {
      'appearance': settings.appearance.name,
      'accent': settings.accent.name,
      'style': settings.style.name,
      'letter_font': settings.letterFont.name,
      'letter_background': settings.letterBg.name,
    }.entries)
      _row(['setting', '', '', '', '', '', e.key, e.value]),
    for (final l in letters.where((l) => l.opened))
      _row([
        'letter',
        '${l.id}',
        _iso(l.openedAt!),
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
Future<File> writeExport(
  String csv, {
  required DateTime now,
  Directory? dir,
}) async {
  final target =
      dir ??
      await getDownloadsDirectory() ??
      Directory(Platform.environment['HOME'] ?? Directory.current.path);
  await target.create(recursive: true);
  String two(int n) => n.toString().padLeft(2, '0');
  final name =
      'verba-amicorum-export-${now.year}-${two(now.month)}-${two(now.day)}';
  var f = File('${target.path}/$name.csv');
  for (var i = 2; await f.exists(); i++) {
    f = File(
      '${target.path}/$name-$i.csv',
    ); // never overwrite an earlier export
  }
  await f.writeAsString(csv);
  return f;
}

// ---- Import ---------------------------------------------------------------------

/// What an exported CSV holds.
class ImportedFile {
  const ImportedFile({
    required this.letters,
    required this.settings,
    required this.skipped,
  });

  /// Opened letters with their dates.
  final List<Letter> letters;

  /// `appearance`, `accent`, `style`, `letter_font`, `letter_background` -> name.
  final Map<String, String> settings;

  /// Letter rows that could not be used (no date, or the text could not be decrypted when exported).
  final int skipped;
}

/// Splits CSV text into rows of cells. Handles quotes, doubled quotes, CRLF and a leading BOM.
List<List<String>> _parseCsv(String text) {
  final src = text.startsWith('\uFEFF') ? text.substring(1) : text;
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < src.length; i++) {
    final c = src[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < src.length && src[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(c);
      }
    } else if (c == '"') {
      quoted = true;
    } else if (c == ',') {
      row.add(cell.toString());
      cell.clear();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < src.length && src[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      rows.add(row);
      row = <String>[];
    } else {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  return rows;
}

/// Undoes the spreadsheet-safety prefix added on export.
String _uncell(String v) =>
    v.startsWith("'") && _formulaStart.hasMatch(v.substring(1))
    ? v.substring(1)
    : v;

/// Reads a file made by [buildExportCsv]. Throws [FormatException] if it is not one.
ImportedFile parseExportCsv(String csv) {
  final rows = _parseCsv(csv).where((r) => r.any((c) => c.isNotEmpty)).toList();
  if (rows.isEmpty) throw const FormatException('The file is empty.');
  final header = rows.first;
  final col = {for (var i = 0; i < header.length; i++) header[i].trim(): i};
  if (![
    'type',
    'received_at',
    'message',
    'setting',
    'value',
  ].every(col.containsKey)) {
    throw const FormatException('This is not a Verba Amicorum export.');
  }
  String at(List<String> r, String name) {
    final i = col[name]!;
    return i < r.length ? _uncell(r[i]) : '';
  }

  final letters = <Letter>[];
  final settings = <String, String>{};
  var skipped = 0;
  for (final r in rows.skip(1)) {
    switch (at(r, 'type')) {
      case 'setting':
        settings[at(r, 'setting')] = at(r, 'value');
      case 'letter':
        final received = DateTime.tryParse(at(r, 'received_at'));
        final opened = DateTime.tryParse(at(r, 'opened_at'));
        final message = at(r, 'message');
        if (received == null ||
            opened == null ||
            message == '(could not be decrypted)') {
          skipped++;
          continue;
        }
        letters.add(
          Letter(
            id: 0, // given a number of its own when merged
            receivedAt: received.toLocal(),
            openedAt: opened.toLocal(),
            content: LetterContent(message: message, name: at(r, 'author')),
          ),
        );
    }
  }
  return ImportedFile(letters: letters, settings: settings, skipped: skipped);
}
