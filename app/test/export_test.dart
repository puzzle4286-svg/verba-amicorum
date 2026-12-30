import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verba_amicorum/core/controller.dart';
import 'package:verba_amicorum/core/crypto.dart';
import 'package:verba_amicorum/core/export.dart';
import 'package:verba_amicorum/core/storage.dart';
import 'package:verba_amicorum/core/version.dart';
import 'package:verba_amicorum/theme/letter_style.dart';

void main() {
  final now = DateTime.utc(2026, 12, 29, 10);
  Letter letter(int id, String msg, String name) => Letter(
    id: id,
    openedAt: DateTime.utc(2026, 12, 28, 9),
    receivedAt: DateTime.utc(2026, 12, 27, 9),
    content: LetterContent(message: msg, name: name),
  );

  test('an export can be read back exactly, odd characters and all', () {
    final tricky = [
      'Hello, "world"\nline two',
      '=SUM(1)',
      "'=already quoted",
      '+1 me too',
      'Ünïcode ✉️ 😀',
      "it's fine",
      ' spaced ',
    ];
    final csv = buildExportCsv(
      letters: [
        for (var i = 0; i < tricky.length; i++)
          letter(i + 1, tricky[i], i.isEven ? 'Sam' : ''),
      ],
      settings: const AppSettings(letterBg: LetterBg.ocean),
      now: now,
    );
    final back = parseExportCsv(csv);
    expect([for (final l in back.letters) l.content!.message], tricky);
    expect(
      [for (final l in back.letters) l.content!.name],
      [for (var i = 0; i < tricky.length; i++) i.isEven ? 'Sam' : ''],
    );
    expect(back.letters.first.openedAt!.toUtc(), DateTime.utc(2026, 12, 28, 9));
    expect(
      back.letters.first.receivedAt.toUtc(),
      DateTime.utc(2026, 12, 27, 9),
    );
    expect(back.settings['letter_background'], 'ocean');
    expect(back.skipped, 0);
  });

  test(
    'only opened letters are exported, and a file that is not an export is refused',
    () {
      final unopened = Letter(
        id: 9,
        receivedAt: now,
        revealDay: 5,
        content: const LetterContent(message: 'later', name: ''),
      );
      final csv = buildExportCsv(
        letters: [letter(1, 'seen', ''), unopened],
        settings: const AppSettings(),
        now: now,
      );
      expect(csv, contains('seen'));
      expect(csv, isNot(contains('later')));
      expect(() => parseExportCsv('hello,world\n1,2'), throwsFormatException);
      expect(() => parseExportCsv(''), throwsFormatException);
    },
  );

  test('CSV has the settings and every letter, quoted properly', () {
    final csv = buildExportCsv(
      letters: [
        letter(2, 'Hello, "world"\nline two', 'Sam'),
        letter(1, 'Plain', ''),
      ],
      settings: const AppSettings(),
      now: now,
    );
    expect(csv.startsWith('﻿type,id,opened_at'), isTrue);
    expect(csv, contains('setting,,,,,,appearance,dark'));
    expect(csv, contains('setting,,,,,,letter_background,oldPaper'));
    expect(
      csv,
      contains(
        'letter,2,2026-12-28T09:00:00.000Z,2026-12-27T09:00:00.000Z,Sam,"Hello, ""world""\nline two"',
      ),
    );
    expect(
      csv,
      contains(
        'letter,1,2026-12-28T09:00:00.000Z,2026-12-27T09:00:00.000Z,,Plain',
      ),
    );
  });

  test('a letter cannot turn into a spreadsheet formula', () {
    final csv = buildExportCsv(
      letters: [
        letter(1, '=HYPERLINK("http://evil.example")', '@me'),
        letter(2, '+1+1', '-x'),
      ],
      settings: const AppSettings(),
      now: now,
    );
    expect(csv, isNot(contains(',=HYPERLINK')));
    expect(csv, contains('\'=HYPERLINK'));
    expect(csv, contains(",'@me,"));
    expect(csv, contains(",'+1+1"));
    expect(csv, contains(",'-x,"));
  });

  test('no keys or tokens in the export', () async {
    final csv = buildExportCsv(
      letters: const [],
      settings: const AppSettings(),
      now: now,
    );
    expect(csv.toLowerCase(), isNot(contains('token')));
    expect(csv.toLowerCase(), isNot(contains('private')));
  });

  test(
    'writeExport saves a file and never overwrites an earlier one',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'verba-amicorum-export',
      );
      addTearDown(() => dir.delete(recursive: true));
      final a = await writeExport('one', now: now, dir: dir);
      final b = await writeExport('two', now: now, dir: dir);
      expect(a.path.endsWith('verba-amicorum-export-2026-12-29.csv'), isTrue);
      expect(b.path.endsWith('verba-amicorum-export-2026-12-29-2.csv'), isTrue);
      expect(a.readAsStringSync(), 'one');
    },
  );

  test('appVersion matches pubspec.yaml', () {
    final line = File(
      'pubspec.yaml',
    ).readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(line.split(':')[1].trim().split('+').first, appVersion);
  });
}
