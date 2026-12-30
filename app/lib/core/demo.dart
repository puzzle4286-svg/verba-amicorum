import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'crypto.dart';
import 'letter.dart';
import 'storage.dart';

/// Offline stand-in for the server, used by the Dev app only.
http.Client demoClient() => MockClient((req) async {
  final body = switch (req.url.path) {
    '/api/me' => {
      'id': 'demomailbox1',
      'paused': false,
      'capacity': 7,
      'weekCount': 4,
      'pending': 2,
      'openedToday': true,
      'nextOpenAt': DateTime.now()
          .add(const Duration(days: 1))
          .toUtc()
          .toIso8601String(),
    },
    '/api/me/letters' => {'letters': <Object>[]},
    '/api/me/style' => {'ok': true},
    _ => {'error': 'demo'},
  };
  return http.Response(
    jsonEncode(body),
    body.containsKey('error') ? 404 : 200,
    headers: {'content-type': 'application/json'},
  );
});

/// A throwaway mailbox with sample letters. [now] keeps them relative to today.
Future<StoredData> demoData(AppSettings settings, DateTime now) async {
  final keys = await LetterCrypto.generateKeyPair();
  final account = Account(
    serverUrl: 'https://demo.verba-amicorum.test',
    id: 'demomailbox1',
    token: 'demo',
    keys: keys,
  );
  const samples = <(int, String, String)>[
    (0, 'Good luck with the new job!', 'Sam'),
    (1, 'Saw this and thought of you', ''),
    (2, 'Thanks for the book tip', 'Priya'),
    (3, 'Miss our Sunday walks', 'Dad'),
    (5, 'Happy birthday, you legend', 'Jo'),
    (6, 'Proud of you. Keep going.', ''),
    (9, 'That playlist was perfect', 'Lena'),
    (12, 'Coffee when you are back?', 'Max'),
    (16, 'You made my week, thank you', 'Ana'),
    (21, 'Remember the lake trip?', 'Tom'),
    (27, 'Hope the move went well', ''),
    (34, 'Sending good vibes your way', 'Ivy'),
  ];
  final letters = <Letter>[
    for (var i = 0; i < samples.length; i++)
      Letter(
        id: i + 1,
        openedAt: DateTime(
          now.year,
          now.month,
          now.day,
          9,
        ).subtract(Duration(days: samples[i].$1)),
        receivedAt: DateTime(
          now.year,
          now.month,
          now.day,
          8,
        ).subtract(Duration(days: samples[i].$1 + 1)),
        content: LetterContent(message: samples[i].$2, name: samples[i].$3),
      ),
  ];
  // Two more, downloaded but not due yet (one opens a day).
  final today = dayIndexOf(now);
  letters.addAll([
    Letter(
      id: 101,
      receivedAt: now.subtract(const Duration(hours: 5)),
      revealDay: today + 1,
      content: const LetterContent(
        message: 'Thinking of you today',
        name: 'Mia',
      ),
    ),
    Letter(
      id: 102,
      receivedAt: now.subtract(const Duration(hours: 2)),
      revealDay: today + 2,
      content: const LetterContent(
        message: 'See you at the weekend!',
        name: '',
      ),
    ),
  ]);
  return StoredData(account: account, settings: settings, letters: letters);
}
