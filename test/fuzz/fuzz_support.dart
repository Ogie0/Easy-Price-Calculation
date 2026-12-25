import 'dart:io';
import 'dart:math';

import 'package:easy_price_calculation/models/article.dart';
import 'package:flutter_test/flutter_test.dart';

/// Faktor für die Zahl der Durchläufe, z. B. `FUZZ=20 flutter test test/fuzz`.
/// Ohne Angabe laufen die Tests kurz genug für jeden Build.
final int fuzzFactor = int.tryParse(Platform.environment['FUZZ'] ?? '') ?? 1;

/// Startwert; mit `FUZZ_SEED=123` lässt sich ein Fehlschlag wiederholen oder
/// ein anderer Bereich durchsuchen.
final int fuzzSeed = int.tryParse(Platform.environment['FUZZ_SEED'] ?? '') ?? 0;

/// Führt [body] mit [runs] verschiedenen Zufallsfolgen aus und nennt im
/// Fehlerfall den Startwert, mit dem er sich wiederholen lässt.
Future<void> fuzz(int runs, Future<void> Function(Random random) body) async {
  for (var i = 0; i < runs * fuzzFactor; i++) {
    final seed = fuzzSeed + i;
    try {
      await body(Random(seed));
    } on Object catch (e, stack) {
      Error.throwWithStackTrace(TestFailure('Startwert $seed: $e'), stack);
    }
  }
}

extension FuzzRandom on Random {
  T pick<T>(List<T> values) => values[nextInt(values.length)];

  bool chance(double p) => nextDouble() < p;

  /// Texte, wie sie niemand erwartet: leer, Emojis, Umbrüche, Trennzeichen …
  String text([int maxParts = 8]) => [
        for (var n = nextInt(maxParts + 1); n > 0; n--)
          pick(const [
            'a', 'B', 'ß', 'Ü', ' ', '  ', '0', '7', ',', '.', '-', '|', '€', '"', '\\', '\n', '\t',
            '👨‍👩‍👧', '🍰', '🇩🇪', 'e\u0301', '\u200b', '\u202e', '\u0000', '\ud800', '漢', 'Bier', 'null',
          ]),
      ].join();

  /// Wie [text], aber nur, was eine Tastatur liefern kann (keine halben Emojis).
  String typed([int maxParts = 8]) => text(maxParts).replaceAll('\ud800', '');

  /// Beliebiger JSON-Wert.
  Object? json([int depth = 2]) => switch (nextInt(depth > 0 ? 9 : 7)) {
        0 => null,
        1 => nextBool(),
        2 => nextInt(2000) - 1000,
        3 => pick(const [-1, 0, 999999, 1000000, 9007199254740991, 9223372036854775807]),
        4 => nextDouble() * 1000,
        5 || 6 => text(),
        7 => [for (var n = nextInt(4); n > 0; n--) json(depth - 1)],
        _ => {for (var n = nextInt(4); n > 0; n--) text(): json(depth - 1)},
      };

  Article article(List<String> ids) => Article(
        id: pick(ids),
        name: 'N${text()}',
        category: pick(ArticleCategory.values),
        priceCents: nextInt(1000000),
        hasDeposit: nextBool(),
        visible: nextBool(),
        custom: nextBool(),
        emoji: chance(0.3) ? '🍰' : null,
      );
}
