import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:verba_amicorum/core/crypto.dart';
import 'package:verba_amicorum/theme/app_theme.dart';
import 'package:verba_amicorum/theme/letter_style.dart';
import 'package:verba_amicorum/web/send_app.dart';
import 'package:verba_amicorum/web/site_api.dart';

const _look = {
  'appearance': 'light',
  'accent': 'rose',
  'font': 'typewriter',
  'bg': 'ocean',
};

/// A fake server for one mailbox owned by [keys].
class _Site {
  _Site(
    this.keys, {
    this.full = false,
    this.paused = false,
    this.exists = true,
    this.style = _look,
  });

  final KeyMaterial keys;
  final bool full, paused, exists;
  final Map<String, Object>? style;
  final posts = <Map<String, dynamic>>[];

  MockClient get client => MockClient((req) async {
    http.Response json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
    if (!exists) return json({'error': 'no_such_mailbox'}, 404);
    if (req.method == 'GET') {
      return json({
        'publicKey': b64Encode(keys.publicKey),
        'paused': paused,
        'full': full,
        'count': full ? 7 : 2,
        'capacity': 7,
        'resetsAt': full ? '2027-01-04T00:00:00.000Z' : null,
        if (style != null) 'style': style,
        'turnstileSiteKey': 'test-site-key',
      });
    }
    posts.add(jsonDecode(req.body) as Map<String, dynamic>);
    return json({'ok': true}, 201);
  });
}

Future<void> _open(
  WidgetTester t,
  _Site site, {
  String path = '/m/abcdefghjkmn',
  void Function(String)? navigate,
}) async {
  t.view.physicalSize = const Size(900, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    SendApp(
      path: path,
      api: SiteApi('https://verba-amicorum.test', client: site.client),
      navigate: navigate ?? (_) {},
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  late KeyMaterial keys;
  setUp(() async => keys = await LetterCrypto.generateKeyPair());

  testWidgets('the home page asks for a code and opens that mailbox', (
    t,
  ) async {
    final went = <String>[];
    await _open(t, _Site(keys), path: '/', navigate: went.add);
    expect(find.text('Verba Amicorum'), findsOneWidget);
    expect(find.text('Words from friends.'), findsOneWidget);
    expect(find.textContaining('Pauca'), findsNothing);

    await t.enterText(find.byKey(const Key('code')), 'abc');
    await t.tap(find.text('Continue'));
    await t.pump();
    expect(find.text('That code looks too short.'), findsOneWidget);
    expect(went, isEmpty);

    await t.enterText(find.byKey(const Key('code')), 'abcd-efgh JKMN');
    await t.tap(find.text('Continue'));
    expect(went, ['/m/abcdefghjkmn']);
  });

  testWidgets('before a code is known the page looks like the app by default', (
    t,
  ) async {
    await _open(t, _Site(keys), path: '/');
    final surface = t.widget<StyledSurface>(find.byType(StyledSurface));
    expect(surface.bg, LetterBg.oldPaper);
    final scheme = Theme.of(t.element(find.text('Continue'))).colorScheme;
    expect(
      scheme.primary,
      buildTheme(AppearanceMode.dark, AccentPalette.teal).colorScheme.primary,
    );
  });

  testWidgets('a mailbox shows up in its owner\'s font, colour and paper', (
    t,
  ) async {
    await _open(t, _Site(keys));
    expect(
      t.widget<StyledSurface>(find.byType(StyledSurface)).bg,
      LetterBg.ocean,
    );
    expect(
      Theme.of(t.element(find.text('Send letter'))).colorScheme.primary,
      buildTheme(AppearanceMode.light, AccentPalette.rose).colorScheme.primary,
    );
    final field = t.widget<TextField>(find.byKey(const Key('message')));
    expect(field.style?.fontFamily, LetterFont.typewriter.family);
    expect(field.style?.color, LetterBg.ocean.ink);
    expect(find.text('2 of 7'), findsOneWidget);
  });

  testWidgets('a mailbox without a saved look uses the defaults', (t) async {
    await _open(t, _Site(keys, style: null));
    expect(
      t.widget<StyledSurface>(find.byType(StyledSurface)).bg,
      LetterBg.oldPaper,
    );
  });

  testWidgets(
    'writing a letter locks it for the owner and sends only ciphertext',
    (t) async {
      final site = _Site(keys);
      await _open(t, site);
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
        reason: 'nothing to send yet',
      );

      await t.enterText(find.byKey(const Key('message')), 'You can do this');
      await t.enterText(find.byKey(const Key('name')), 'Sam');
      await t.pump();
      await t.tap(find.text('Send letter'));
      await t.pumpAndSettle();

      expect(find.text('Letter sent'), findsOneWidget);
      expect(find.textContaining('4 more letters'), findsOneWidget);
      expect(site.posts, hasLength(1));
      final post = site.posts.single;
      expect(post['captcha'], isNotEmpty);
      expect(jsonEncode(post), isNot(contains('You can do this')));
      final out = await LetterCrypto.decrypt(
        keys: keys,
        epk: post['epk'] as String,
        nonce: post['n'] as String,
        ct: post['ct'] as String,
      );
      expect((out.message, out.name), ('You can do this', 'Sam'));
    },
  );

  testWidgets('a full mailbox says when to come back', (t) async {
    await _open(t, _Site(keys, full: true));
    expect(find.text('This mailbox is full'), findsOneWidget);
    expect(
      find.textContaining('Come back on Monday to send another letter'),
      findsOneWidget,
    );
    expect(find.text('Send letter'), findsNothing);
  });

  testWidgets('a paused mailbox says so', (t) async {
    await _open(t, _Site(keys, paused: true));
    expect(find.text('Not taking letters right now'), findsOneWidget);
  });

  testWidgets('a wrong code is not found, with a way back', (t) async {
    final went = <String>[];
    await _open(t, _Site(keys, exists: false), navigate: went.add);
    expect(find.text('Code not found'), findsOneWidget);
    await t.tap(find.text('Enter another code'));
    expect(went, ['/']);
  });

  testWidgets(
    '/admin lists mailboxes, marks the inactive ones, and deletes after a confirmation',
    (t) async {
      final now = DateTime.now();
      final deleted = <String>[];
      final created = <Map<String, dynamic>>[];
      final given = <Map<String, dynamic>>[];
      final client = MockClient((req) async {
        http.Response json(Object body, [int status = 200]) => http.Response(
          jsonEncode(body),
          status,
          headers: {'content-type': 'application/json'},
        );
        if (req.headers['authorization'] != 'Bearer right') {
          return json({'error': 'unauthorized'}, 401);
        }
        if (req.method == 'DELETE') {
          deleted.add(req.url.path);
          return json({'ok': true});
        }
        int ms(DateTime d) => d.millisecondsSinceEpoch;
        if (req.url.path == '/api/admin/invites' && req.method == 'POST') {
          created.add(jsonDecode(req.body) as Map<String, dynamic>);
          return json({
            'codes': ['NEWC-ODEX-XXXX'],
          }, 201);
        }
        if (req.url.path.endsWith('/given')) {
          given.add(jsonDecode(req.body) as Map<String, dynamic>);
          return json({'ok': true});
        }
        if (req.url.path == '/api/admin/invites') {
          return json({
            'invites': [
              {
                'id': 3,
                'code': 'ABCD-EFGH-JKMN',
                'createdAt': ms(now),
                'expiresAt': ms(now.add(const Duration(days: 9))),
                'givenOut': false,
                'usedAt': null,
              },
              {
                'id': 2,
                'code': null,
                'createdAt': ms(now),
                'expiresAt': ms(now.add(const Duration(days: 9))),
                'givenOut': true,
                'usedAt': ms(DateTime(2027, 1, 5, 14, 30)),
              },
            ],
          });
        }
        return json({
          'mailboxes': [
            {
              'id': 'aaaaaaaa11111111',
              'createdAt': ms(now.subtract(const Duration(days: 30))),
              'lastSeenAt': ms(now.subtract(const Duration(hours: 3))),
              'paused': false,
              'tzOffset': 0,
              'letters': [
                {
                  'id': 1,
                  'receivedAt': ms(now),
                  'revealDay': 1,
                  'openedAt': null,
                  'encrypted': 'AbCd… (1387 characters)',
                },
              ],
            },
            {
              'id': 'bbbbbbbb22222222',
              'createdAt': ms(now.subtract(const Duration(days: 40))),
              'lastSeenAt': ms(now.subtract(const Duration(days: 20))),
              'paused': false,
              'tzOffset': 0,
              'letters': [],
            },
          ],
        });
      });
      t.view.physicalSize = const Size(900, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        SendApp(
          path: '/admin',
          api: SiteApi('https://verba-amicorum.test', client: client),
          navigate: (_) {},
        ),
      );
      await t.pumpAndSettle();

      await t.enterText(find.byKey(const Key('admin-token')), 'wrong');
      await t.tap(find.text('Show'));
      await t.pumpAndSettle();
      expect(find.text('That token is not right.'), findsOneWidget);

      await t.enterText(find.byKey(const Key('admin-token')), 'right');
      await t.tap(find.text('Show'));
      await t.pumpAndSettle();
      expect(find.text('2 mailboxes, 1 inactive'), findsOneWidget);
      expect(find.textContaining('last seen 3 hours ago'), findsOneWidget);
      expect(
        find.textContaining('Inactive · created 40 days ago'),
        findsOneWidget,
      );

      // Invite codes: only unused ones are listed; an activated one is not shown.
      expect(find.text('ABCD-EFGH-JKMN'), findsOneWidget);
      expect(find.textContaining('Not used yet'), findsOneWidget);
      expect(find.textContaining('Activated'), findsNothing);
      await t.tap(find.byType(Switch).first);
      await t.pumpAndSettle();
      expect(given, [
        {'givenOut': true},
      ]);
      await t.enterText(find.byKey(const Key('invite-count')), '3');
      await t.enterText(find.byKey(const Key('invite-days')), '7');
      await t.tap(find.text('Create'));
      await t.pumpAndSettle();
      expect(created, [
        {'count': 3, 'days': 7},
      ]);

      await t.scrollUntilVisible(
        find.textContaining('bbbbbbbb'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.tap(find.textContaining('bbbbbbbb'));
      await t.pumpAndSettle();
      await t.tap(find.text('Delete mailbox'));
      await t.pumpAndSettle();
      expect(deleted, isEmpty, reason: 'asks first');
      await t.tap(find.text('Delete'));
      await t.pumpAndSettle();
      expect(deleted, ['/api/admin/mailboxes/bbbbbbbb22222222']);
    },
  );
}
