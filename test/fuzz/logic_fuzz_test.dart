import 'dart:convert';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:easy_price_calculation/models/article.dart';
import 'package:easy_price_calculation/models/cart_item.dart';
import 'package:easy_price_calculation/models/default_articles.dart';
import 'package:easy_price_calculation/providers/appearance_provider.dart';
import 'package:easy_price_calculation/providers/cart_provider.dart';
import 'package:easy_price_calculation/providers/catalog_provider.dart';
import 'package:easy_price_calculation/providers/checkout_provider.dart';
import 'package:easy_price_calculation/services/app_storage.dart';
import 'package:easy_price_calculation/services/catalog_transfer.dart';
import 'package:easy_price_calculation/services/qr_image_decoder.dart';
import 'package:easy_price_calculation/utils/money.dart';
import 'package:easy_price_calculation/widgets/article_grid.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'fuzz_support.dart';

/// Was für jedes Sortiment gelten muss, egal woher es kommt.
void checkCatalog(CatalogProvider catalog) {
  final ids = [for (final a in catalog.all) a.id];
  expect(ids.toSet().length, ids.length, reason: 'doppelte Artikel-IDs: $ids');
  expect(ids, containsAll([for (final a in kDefaultArticles) a.id]));
  expect(catalog.depositCents, inInclusiveRange(0, 999999));
  for (final a in catalog.all) {
    expect(a.priceCents, inInclusiveRange(0, 999999), reason: a.id);
    expect(a.name.trim(), isNotEmpty, reason: a.id);
  }
  for (final def in kDefaultArticles) {
    expect(catalog.articleById(def.id).name, def.name);
    expect(catalog.articleById(def.id).custom, isFalse);
  }
}

List<Object?> snapshot(CatalogProvider c) =>
    [c.depositCents, for (final a in c.all) jsonEncode(a.toJson())];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Beträge: Eingabe und Anzeige passen zusammen', () => fuzz(5000, (r) async {
        final cents = r.nextInt(1000000);
        expect(parseCents(centsToInput(cents)), cents);
        expect(parseCents(formatCents(cents)), cents);
        final junk = r.text();
        final parsed = parseCents(junk);
        if (parsed != null) expect(parsed, greaterThanOrEqualTo(0));

        // Die Stückelung ergibt genau das Rückgeld.
        var sum = 0;
        for (final part in changeBreakdown(cents).split(' + ').where((p) => p.isNotEmpty)) {
          final m = RegExp(r'^(?:(\d+) × )?(\d+) (€|ct)$').firstMatch(part)!;
          sum += int.parse(m[1] ?? '1') * int.parse(m[2]!) * (m[3] == '€' ? 100 : 1);
        }
        expect(sum, cents);
      }));

  test('Ziffernblock: jede Taste wirkt ganz oder gar nicht', () => fuzz(2000, (r) async {
        final checkout = CheckoutProvider();
        for (var i = 0; i < 25; i++) {
          final before = checkout.input;
          switch (r.nextInt(8)) {
            case 0:
              checkout.pressDecimal();
            case 1:
              checkout.backspace();
              expect(checkout.input.length, max(0, before.length - 1));
            case 2:
              final cents = r.nextInt(r.nextBool() ? 10000 : 3000000);
              checkout.setAmount(cents);
              expect(checkout.givenCents, cents);
              // „Rückgängig“ holt jede mögliche Eingabe zurück.
              final input = checkout.input;
              checkout
                ..reset()
                ..restoreInput(input);
              expect(checkout.givenCents, cents, reason: 'Rückgängig für "$input"');
            case 3:
              checkout.pressDoubleZero();
              final given = checkout.givenCents ?? 0;
              final old = parseCents(before) ?? 0;
              expect(given == old || (!before.contains(',') && given == old * 100), isTrue,
                  reason: '"$before" + 00 = "${checkout.input}"');
            default:
              checkout.pressDigit(r.nextInt(10));
          }
          if (checkout.input.isNotEmpty) expect(checkout.givenCents, isNotNull);
        }
      }));

  test('Warenkorb gegen ein einfaches Vergleichsmodell', () => fuzz(400, (r) async {
        final catalog = CatalogProvider();
        final cart = CartProvider(catalog);
        final checkout = CheckoutProvider(cart: cart);
        // Vergleichsmodell: (Art, Artikel bzw. Text, Preis, Pfand).
        var model = <(CartItemType, String, int, int)>[];

        void removeLast(bool Function((CartItemType, String, int, int)) test) {
          final i = model.lastIndexWhere(test);
          if (i != -1) model.removeAt(i);
        }

        for (var step = 0; step < 60; step++) {
          final quantity = r.pick(const [0, 1, 1, 1, 2, 6, 10]);
          final article = r.pick(catalog.all);
          switch (r.nextInt(12)) {
            case 0 || 1 || 2:
              cart.addArticle(article, quantity: quantity);
              for (var i = 0; i < quantity; i++) {
                model.add((CartItemType.article, article.id, article.priceCents,
                    article.hasDeposit ? catalog.depositCents : 0));
              }
            case 3:
              cart.addDepositReturn(quantity: quantity);
              for (var i = 0; i < quantity; i++) {
                model.add((CartItemType.depositReturn, '', -catalog.depositCents, 0));
              }
            case 4:
              final label = r.text(), cents = r.nextInt(2000) - 1000;
              cart.addFreeAmount(label, cents, quantity: quantity);
              for (var i = 0; i < quantity; i++) {
                model.add((CartItemType.freeAmount, label, cents, 0));
              }
            case 5:
              cart.removeLastOf(article.id);
              removeLast((m) => m.$1 == CartItemType.article && m.$2 == article.id);
            case 6:
              cart.removeLastDepositReturn();
              removeLast((m) => m.$1 == CartItemType.depositReturn);
            case 7:
              cart.removeLastFreeAmount();
              removeLast((m) => m.$1 == CartItemType.freeAmount);
            case 8:
              if (cart.lines.isEmpty) break;
              final line = r.pick(cart.lines);
              final item = line.items.last;
              cart.removeOneOf(line);
              if (!line.isDeposit) {
                removeLast((m) =>
                    m.$1 == item.type &&
                    m.$2 == (item.articleId ?? (item.type == CartItemType.freeAmount ? item.label : '')) &&
                    m.$3 == item.priceCents);
              }
            case 9:
              final items = List.of(cart.items);
              checkout.setAmount(r.nextInt(5000));
              cart.clear();
              expect(cart.totalCents, 0);
              if (items.isNotEmpty) expect(checkout.input, isEmpty);
              if (r.nextBool()) {
                expect(cart.restore(items), items.isNotEmpty);
              } else {
                model = [];
              }
            case 10:
              catalog
                ..setPrice(article.id, r.nextInt(1000))
                ..setHasDeposit(article.id, r.nextBool());
            default:
              catalog.setDeposit(r.pick(const [0, 100, 200, 250]));
          }

          expect(cart.totalCents, model.fold(0, (s, m) => s + m.$3 + m.$4), reason: 'Schritt $step');
          expect(cart.isEmpty, model.isEmpty);
          for (final a in catalog.all) {
            expect(cart.countOf(a.id),
                model.where((m) => m.$1 == CartItemType.article && m.$2 == a.id).length);
          }
          expect(cart.lines.fold(0, (s, l) => s + l.totalCents), cart.totalCents);
          expect(cart.lines.fold(0, (s, l) => s + l.quantity), cart.items.length);
        }
      }));

  test('Sortiment: zufällige Änderungen überstehen jeden Neustart', () => fuzz(150, (r) async {
        SharedPreferences.setMockInitialValues({});
        final storage = await AppStorage.open();
        var catalog = CatalogProvider(storage: storage);
        for (var step = 0; step < 40; step++) {
          final a = r.pick(catalog.all);
          final category = r.pick(ArticleCategory.values);
          switch (r.nextInt(9)) {
            case 0:
              catalog.setPrice(a.id, r.nextInt(1000000));
            case 1:
              catalog.setVisible(a.id, r.nextBool());
            case 2:
              catalog.setHasDeposit(a.id, r.nextBool());
            case 3:
              catalog.addCustom(name: 'x${r.typed()}', category: category, priceCents: r.nextInt(999), emoji: r.typed(1));
            case 4:
              catalog.removeCustom(a.id);
              expect(catalog.articleOrNull(a.id) == null, a.custom);
            case 5:
              if (a.custom) {
                catalog.updateCustom(a.id,
                    name: 'y${r.typed()}', category: category, priceCents: 5, hasDeposit: r.nextBool(), emoji: r.typed(1));
              }
            case 6:
              final before = catalog.allOf(category).map((x) => x.id).toSet();
              catalog.moveArticle(category, r.nextInt(20) - 3, r.nextInt(30) - 5);
              expect(catalog.allOf(category).map((x) => x.id).toSet(), before);
            case 7:
              catalog.setImage(a.id, r.nextBool() ? null : 'foto${r.nextInt(9)}');
            default:
              catalog.setDeposit(r.nextInt(1000));
          }
          checkCatalog(catalog);
        }
        final restarted = CatalogProvider(storage: storage);
        expect(snapshot(restarted), snapshot(catalog));
        // … und die Übertragung per QR-Code.
        final transfer =
            CatalogTransfer.decode(CatalogTransfer(articles: catalog.all, depositCents: catalog.depositCents).encode())!;
        final other = CatalogProvider()..replaceAll(transfer.articles, transfer.depositCents);
        checkCatalog(other);
        expect([for (final x in other.all) (x.id, x.priceCents, x.visible, x.hasDeposit)],
            [for (final x in catalog.all) (x.id, x.priceCents, x.visible, x.hasDeposit)]);
      }));

  test('Beschädigter Speicher: App startet trotzdem mit gültigem Sortiment', () => fuzz(3000, (r) async {
        final ids = ['bier', 'steak', 'custom_1', 'custom_2', ''];
        Object? entry() {
          final map = <String, Object?>{...r.article(ids).toJson()};
          for (var n = r.nextInt(3); n > 0; n--) {
            map[r.pick(map.keys.toList())] = r.json();
          }
          return r.chance(0.1) ? r.json() : map;
        }

        var raw = jsonEncode([for (var n = r.nextInt(8); n > 0; n--) entry()]);
        if (r.chance(0.2) && raw.isNotEmpty) raw = raw.substring(0, r.nextInt(raw.length));
        Object odd(Object normal) => r.pick([normal, normal, 'text', -5, 1 << 40, true, 1.5]);
        SharedPreferences.setMockInitialValues({
          if (r.chance(0.8)) 'articles_v2': r.chance(0.9) ? raw : odd(raw),
          if (r.nextBool()) 'deposit_cents': odd(200),
          if (r.nextBool()) 'price_cents_bier': odd(300),
          if (r.nextBool()) 'theme_mode': odd('dark'),
          if (r.nextBool()) 'swipe_tabs': odd(false),
          if (r.nextBool()) 'show_images': odd(false),
          if (r.nextBool()) 'setup_hint_dismissed': odd(true),
          if (r.nextBool()) 'pending_image_article': odd('bier'),
          if (r.nextBool()) 'photo_x': odd('AAAA'),
        });
        final storage = await AppStorage.open();
        checkCatalog(CatalogProvider(storage: storage));
        AppearanceProvider(storage: storage);
        storage
          ..loadPendingImage()
          ..loadPhoto('x');
      }));

  test('Fremde und beschädigte QR-Codes: ablehnen oder gültig übernehmen', () => fuzz(3000, (r) async {
        final ids = ['bier', 'steak', 'custom_1', 'custom_2', 'fremd'];
        String pack(Object? data) =>
            'KNUELLE1:${base64Url.encode(const GZipEncoder().encodeBytes(utf8.encode(jsonEncode(data))))}';
        List<Object?> row() {
          final a = r.article(ids);
          final list = <Object?>[
            a.id, a.name, a.category.index, a.priceCents, r.nextInt(2), r.nextInt(2), r.nextInt(2), a.emoji ?? '',
          ];
          if (r.chance(0.15)) list[r.nextInt(8)] = r.json();
          if (r.chance(0.05)) list.removeLast();
          return list;
        }

        var code = r.chance(0.1)
            ? pack(r.json())
            : pack({
                'd': r.chance(0.1) ? r.json() : r.nextInt(1000),
                'a': [for (var n = r.nextInt(6); n > 0; n--) row()],
              });
        if (r.chance(0.3)) {
          final i = r.nextInt(code.length);
          code = r.nextBool() ? code.substring(0, i) : code.replaceRange(i, i + 1, r.text(2));
        }
        final transfer = CatalogTransfer.decode(code);
        if (transfer == null) return;
        SharedPreferences.setMockInitialValues({});
        final storage = await AppStorage.open();
        final catalog = CatalogProvider(storage: storage)
          ..replaceAll(transfer.articles, transfer.depositCents);
        checkCatalog(catalog);
        expect(snapshot(CatalogProvider(storage: storage)), snapshot(catalog));
      }));

  test('Bilder: beschädigte Dateien liefern null statt eines Absturzes', () => fuzz(300, (r) async {
        final image = img.Image(width: 1 + r.nextInt(60), height: 1 + r.nextInt(60));
        for (final p in image) {
          p.setRgb(r.nextInt(256), r.nextInt(256), r.nextInt(256));
        }
        final bytes = switch (r.nextInt(5)) {
          0 => img.encodePng(image),
          1 => img.encodeJpg(image),
          2 => img.encodeGif(image),
          3 => img.encodeBmp(image),
          _ => img.encodeTiff(image),
        };
        // Kopfdaten (Größenangaben) und Inhalt verfälschen oder abschneiden.
        for (var n = r.nextInt(6); n > 0; n--) {
          bytes[r.nextInt(r.nextBool() ? min(40, bytes.length) : bytes.length)] = r.nextInt(256);
        }
        final cut = r.chance(0.4) ? bytes.sublist(0, r.nextInt(bytes.length)) : bytes;
        expect(decodeQrFromImage(cut), isNull);
      }), timeout: const Timeout(Duration(minutes: 30)));

  test('Extrem lange, schmale Bilder', () {
    for (final (w, h) in const [(4000, 1), (1, 4000), (9000, 2)]) {
      expect(decodeQrFromImage(img.encodePng(img.Image(width: w, height: h))), isNull);
    }
  });

  test('Kachelraster: feststehende Kacheln liegen immer ganz im Bild', () => fuzz(5000, (r) async {
        final count = r.nextInt(30);
        final size = Size(150 + r.nextDouble() * 1500, r.nextDouble() * 1500);
        final fit = GridFit.of(count, size, padding: 12, spacing: 12);
        expect(fit.columns, greaterThan(0));
        expect(fit.aspectRatio, inInclusiveRange(0.01, 100));
        if (fit.scrolls || count == 0) return;
        final rows = (count / fit.columns).ceil();
        final width = (size.width - 24 - (fit.columns - 1) * 12) / fit.columns;
        final height = 24 + rows * width / fit.aspectRatio + (rows - 1) * 12;
        expect(height, lessThanOrEqualTo(size.height), reason: '$count Kacheln in $size');
      }));
}
