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

const _look = {'appearance': 'light', 'accent': 'rose', 'font': 'typewriter', 'bg': 'ocean'};

/// A fake server for one mailbox owned by [keys].
class _Site {
  _Site(this.keys, {this.full = false, this.paused = false, this.exists = true, this.style = _look});

  final KeyMaterial keys;
  final bool full, paused, exists;
  final Map<String, Object>? style;
  final posts = <Map<String, dynamic>>[];

  MockClient get client => MockClient((req) async {
    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});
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

Future<void> _open(WidgetTester t, _Site site, {String path = '/m/abcdefghjkmn', void Function(String)? navigate}) async {
  t.view.physicalSize = const Size(900, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(SendApp(
    path: path,
    api: SiteApi('https://verba-amicorum.test', client: site.client),
    navigate: navigate ?? (_) {},
  ));
  await t.pumpAndSettle();
}

void main() {
  late KeyMaterial keys;
  setUp(() async => keys = await LetterCrypto.generateKeyPair());

  testWidgets('the home page asks for a code and opens that mailbox', (t) async {
    final went = <String>[];
    await _open(t, _Site(keys), path: '/', navigate: went.add);
    expect(find.text('Verba Amicorum'), findsOneWidget);
    expect(find.text('Words of friends.'), findsOneWidget);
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

  testWidgets('before a code is known the page looks like the app by default', (t) async {
    await _open(t, _Site(keys), path: '/');
    final surface = t.widget<StyledSurface>(find.byType(StyledSurface));
    expect(surface.bg, LetterBg.oldPaper);
    final scheme = Theme.of(t.element(find.text('Continue'))).colorScheme;
    expect(scheme.primary, buildTheme(AppearanceMode.dark, AccentPalette.teal).colorScheme.primary);
  });

  testWidgets('a mailbox shows up in its owner\'s font, colour and paper', (t) async {
    await _open(t, _Site(keys));
    expect(t.widget<StyledSurface>(find.byType(StyledSurface)).bg, LetterBg.ocean);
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
    expect(t.widget<StyledSurface>(find.byType(StyledSurface)).bg, LetterBg.oldPaper);
  });

  testWidgets('writing a letter locks it for the owner and sends only ciphertext', (t) async {
    final site = _Site(keys);
    await _open(t, site);
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull, reason: 'nothing to send yet');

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
  });

  testWidgets('a full mailbox says when to come back', (t) async {
    await _open(t, _Site(keys, full: true));
    expect(find.text('This mailbox is full'), findsOneWidget);
    expect(find.textContaining('Come back on Monday to send another letter'), findsOneWidget);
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
}
