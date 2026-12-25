import 'dart:io';
import 'dart:math';

import 'package:easy_price_calculation/main.dart';
import 'package:easy_price_calculation/providers/cart_provider.dart';
import 'package:easy_price_calculation/providers/catalog_provider.dart';
import 'package:easy_price_calculation/screens/catalog_share_screen.dart';
import 'package:easy_price_calculation/screens/checkout_screen.dart';
import 'package:easy_price_calculation/screens/home_screen.dart';
import 'package:easy_price_calculation/services/app_storage.dart';
import 'package:easy_price_calculation/services/article_image_store.dart';
import 'package:easy_price_calculation/services/catalog_transfer.dart';
import 'package:easy_price_calculation/utils/money.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fuzz_support.dart';

/// Übliche und ungünstige Bildschirme: kleine und große Handys, iPhone im
/// Browser, Tablets, sehr flache Fenster.
const _screens = [
  Size(320, 480), Size(320, 568), Size(360, 640), Size(390, 664), Size(402, 650), Size(402, 874),
  Size(440, 956), Size(480, 1040), Size(600, 960), Size(768, 1024), Size(1024, 600), Size(1024, 768),
  Size(1280, 800), Size(1366, 1024),
  // iPhone quer im Browser (lässt sich dort nicht sperren).
  Size(667, 331), Size(852, 353),
];

void main() {
  // Echte Schrift: Die Test-Schrift ist etwa doppelt so breit und würde
  // Überläufe melden, die es in der App nicht gibt.
  setUpAll(() async {
    final loader = FontLoader('Roboto');
    for (final file in Directory('assets/fonts').listSync().whereType<File>()) {
      if (file.path.endsWith('.ttf')) {
        loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      }
    }
    await loader.load();
  });

  for (var n = 0; n < 8 * fuzzFactor; n++) {
    final seed = fuzzSeed + n;
    testWidgets('Zufällig bedienen, Startwert $seed', (tester) async {
      // Merkt sich, welches Widget einen Fehler gemeldet hat.
      final report = FlutterError.onError;
      final details = <String>[];
      FlutterError.onError = (d) {
        if (details.length < 3) details.add('$d');
        report?.call(d);
      };
      try {
        await _monkey(tester, Random(seed), details);
      } finally {
        FlutterError.onError = report;
      }
    });
  }

  for (final phone in const [true, false]) {
    testWidgets('Zwei Tipps auf „Abschließen“ im selben Moment (${phone ? 'Handy' : 'Tablet'})',
        (tester) async {
    _setScreen(tester, phone ? const Size(400, 800) : const Size(1280, 800), 1);
    await tester.pumpWidget(const KassenRoot());
    await tester.tap(find.text('Bratwurst'));
    await tester.pump();
    if (phone) {
      await tester.tap(find.text('Kasse'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Passend'));
    await tester.pump();
    final button = tester.getCenter(find.byKey(const ValueKey('complete')));
    await tester.tapAt(button);
    await tester.tapAt(button);
    await tester.pumpAndSettle();
    expect(find.byType(CheckoutScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    // „Rückgängig“ gehört weiterhin zum abgeschlossenen Kauf.
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(find.text('3,00 €'), findsWidgets);
    expect(tester.widget<Text>(find.byKey(const ValueKey('cart-total'))).data, '3,00 €');
    });
  }
}

void _setScreen(WidgetTester tester, Size size, double textScale) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _monkey(WidgetTester tester, Random r, List<String> details) async {
  final size = r.pick(_screens);
  final textScale = r.pick(const [0.85, 1.0, 1.0, 1.3, 2.0]);
  _setScreen(tester, size, textScale);

  SharedPreferences.setMockInitialValues({
    'theme_mode': r.pick(const ['light', 'dark', 'system']),
    if (r.nextBool()) 'setup_hint_dismissed': true,
  });
  final storage = await AppStorage.open();

  final original = chooseCatalogSource;
  chooseCatalogSource = (_) async {
    if (r.chance(0.3)) return null;
    final code = CatalogTransfer(
      articles: [for (var n = r.nextInt(20); n > 0; n--) r.article(['bier', 'steak', 'pommes', 'custom_${r.nextInt(9)}'])],
      depositCents: r.nextInt(500),
    ).encode();
    return CatalogTransfer.decode(code);
  };
  addTearDown(() => chooseCatalogSource = original);

  final log = <String>['Bildschirm $size, Schrift ×$textScale'];
  void check() {
    final error = tester.takeException();
    if (error != null) fail('$error\n${details.join('\n')}\nAblauf:\n${log.join('\n')}');
    if (find.byType(HomeScreen, skipOffstage: false).evaluate().isEmpty) {
      fail('Startseite verschwunden\nAblauf:\n${log.join('\n')}');
    }
  }

  await tester.pumpWidget(KassenRoot(storage: storage, imageStore: _RandomImageStore(r)));
  await tester.pump();
  check();

  final tappable = find.byWidgetPredicate((w) =>
      (w is InkResponse && (w.onTap != null || w.onLongPress != null)) || w is Switch || w is TextField);

  for (var step = 0; step < 150; step++) {
    final targets = tappable.hitTestable().evaluate().toList();
    final roll = r.nextInt(100);
    if (roll < 72 && targets.isNotEmpty) {
      final element = r.pick(targets);
      final widget = element.widget;
      final position = tester.getCenter(find.byElementPredicate((e) => e == element));
      final texts = find
          .descendant(of: find.byElementPredicate((e) => e == element), matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .join('/');
      if (widget is TextField) {
        final text = r.pick(['1960', '1960', '0', '12,34', '9999,99', '5.', ',', '', r.typed(), r.typed(20)]);
        log.add('$step Text "$text"');
        await tester.tapAt(position);
        await tester.pump();
        // Die Eingabe kann das Feld inzwischen verloren haben.
        if (tester.testTextInput.hasAnyClients) tester.testTextInput.enterText(text);
        if (r.chance(0.3)) await tester.testTextInput.receiveAction(TextInputAction.done);
      } else if (r.chance(0.12)) {
        log.add('$step lange drücken "$texts"');
        await tester.longPressAt(position);
      } else {
        final taps = r.chance(0.15) ? 2 : 1;
        log.add('$step ${taps}x tippen "$texts" ${widget.runtimeType}');
        for (var i = 0; i < taps; i++) {
          await tester.tapAt(position);
        }
      }
    } else if (roll < 87) {
      final from = Offset(r.nextDouble() * size.width, r.nextDouble() * size.height);
      final by = Offset(r.nextDouble() * 600 - 300, r.nextDouble() * 1000 - 500);
      log.add('$step wischen $from $by');
      await tester.flingFrom(from, by, 200 + r.nextDouble() * 2000);
    } else if (roll < 94) {
      log.add('$step zurück');
      await tester.binding.handlePopRoute();
    } else {
      // Tastatur auf/zu.
      final open = r.nextBool();
      log.add('$step Tastatur $open');
      tester.view.viewInsets = open ? FakeViewPadding(bottom: size.height * 0.4) : FakeViewPadding.zero;
    }
    // Mal mitten in der Animation weitermachen, mal abwarten.
    await tester.pump(Duration(milliseconds: r.pick(const [0, 16, 100])));
    check();
    if (r.chance(0.7)) {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      check();
    }

    final context = tester.element(find.byType(HomeScreen, skipOffstage: false));
    final cart = context.read<CartProvider>();
    for (final e in find.byKey(const ValueKey('cart-total')).evaluate()) {
      expect((e.widget as Text).data, formatCents(cart.totalCents), reason: log.join('\n'));
    }
  }

  // Danach muss sich die Kasse noch normal bedienen lassen.
  tester.view.viewInsets = FakeViewPadding.zero;
  final navigator = Navigator.of(tester.element(find.byType(HomeScreen, skipOffstage: false)));
  navigator.popUntil((route) => route.isFirst);
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
  check();
  final context = tester.element(find.byType(HomeScreen));
  final catalog = context.read<CatalogProvider>();
  final ids = [for (final a in catalog.all) a.id];
  expect(ids.toSet().length, ids.length, reason: log.join('\n'));
  // Alles Angezeigte ist auch gespeichert.
  final restarted = CatalogProvider(storage: storage);
  expect([for (final a in restarted.all) a.toJson()], [for (final a in catalog.all) a.toJson()]);

  // Offene Meldungen und Zeitgeber auslaufen lassen.
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 10));
}

/// Galerie und Kamera gibt es im Test nicht: zufällig Foto, Abbruch, Fehler.
class _RandomImageStore extends ArticleImageStore {
  final Random random;

  _RandomImageStore(this.random);

  @override
  Future<String?> pick(String articleId, ImageSource source) async => switch (random.nextInt(3)) {
        0 => null,
        1 => throw const FileSystemException('Speicher voll'),
        _ => '/gibt/es/nicht/${random.nextInt(100)}.jpg',
      };

  @override
  Future<void> delete(String? path) async {}
}
