import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/article.dart';
import '../providers/cart_provider.dart';
import '../providers/catalog_provider.dart';
import '../providers/quantity_provider.dart';
import '../utils/haptics.dart';
import '../utils/money.dart';
import 'article_art.dart';
import 'free_amount_dialog.dart';

/// Kachelraster der Artikel einer Kategorie. Tippen legt den Artikel in den
/// Warenkorb, langes Drücken storniert die letzte Einheit. Die Kacheln werden
/// so groß gewählt, dass möglichst alle ohne Scrollen sichtbar sind.
class ArticleGrid extends StatelessWidget {
  final List<Article> articles;

  /// Zeigt zusätzlich eine Kachel für die Pfandrückgabe.
  final bool showDepositReturn;

  /// Zeigt zusätzlich die Kachel „Freier Betrag“.
  final bool showFreeAmount;

  const ArticleGrid({
    super.key,
    required this.articles,
    this.showDepositReturn = false,
    this.showFreeAmount = false,
  });

  static const double _padding = 12;
  static const double _spacing = 12;

  @override
  Widget build(BuildContext context) {
    final extras = [
      if (showDepositReturn) const DepositReturnTile(),
      if (showFreeAmount) const FreeAmountTile(),
    ];
    final count = articles.length + extras.length;

    final grid = LayoutBuilder(
      builder: (context, constraints) {
        final fit = GridFit.of(count, constraints.biggest, padding: _padding, spacing: _spacing);
        return GridView.builder(
          // Passen alle Kacheln, steht das Raster fest (auf dem iPhone würde
          // es sonst beim Wischen federn). Sonst scrollt es wie gewohnt.
          primary: false,
          physics: fit.scrolls ? null : const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(_padding),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: fit.columns,
            mainAxisSpacing: _spacing,
            crossAxisSpacing: _spacing,
            childAspectRatio: fit.aspectRatio,
          ),
          itemCount: count,
          itemBuilder: (context, index) => index < articles.length
              ? ArticleTile(article: articles[index])
              : extras[index - articles.length],
        );
      },
    );
    if (articles.isNotEmpty) return grid;

    // Alle Artikel ausgeblendet: Hinweis, Sonderkacheln bleiben erreichbar.
    const hint = Padding(
      padding: EdgeInsets.fromLTRB(32, 24, 32, 0),
      child: Text(
        'Hier ist gerade nichts sichtbar.\n'
        'In den Einstellungen lassen sich Artikel über „Anzeigen“ einblenden.',
        textAlign: TextAlign.center,
      ),
    );
    return Column(
      children: [
        hint,
        if (extras.isNotEmpty) Expanded(child: grid) else const Spacer(),
      ],
    );
  }
}

/// Spaltenzahl und Seitenverhältnis (Breite / Höhe) der Kacheln.
class GridFit {
  final int columns;
  final double aspectRatio;

  /// Passen nicht alle Kacheln, muss das Raster scrollen.
  final bool scrolls;

  const GridFit(this.columns, this.aspectRatio, {this.scrolls = false});

  /// Unterhalb dieser Kantenlänge wird gescrollt statt weiter verkleinert.
  static const double minTileExtent = 90;

  /// Kachelgröße, wenn gescrollt werden muss: kompakt, damit trotzdem
  /// möglichst viele zu sehen sind (z. B. im Browser auf dem iPhone, wo die
  /// Leisten des Browsers Platz kosten).
  static const double compactTileWidth = 110;
  static const double compactTileHeight = 110;

  /// Wählt die Spaltenzahl, bei der die Kacheln am größten werden und
  /// trotzdem alle in [size] passen. Würden sie dabei zu klein, gibt es
  /// stattdessen kompakte Kacheln und das Raster scrollt.
  factory GridFit.of(int count, Size size, {required double padding, required double spacing}) {
    final width = size.width - 2 * padding;
    // 1 px Reserve gegen Rundungsfehler, damit nichts minimal scrollt.
    final height = size.height - 2 * padding - 1;

    var best = const GridFit(2, 1);
    var bestExtent = 0.0;
    if (count > 0 && width > 0 && height.isFinite && height > 0) {
      for (var columns = 1; columns <= count; columns++) {
        final rows = (count / columns).ceil();
        final tileWidth = (width - (columns - 1) * spacing) / columns;
        final tileHeight = (height - (rows - 1) * spacing) / rows;
        final extent = math.min(tileWidth, tileHeight);
        if (extent > bestExtent) {
          bestExtent = extent;
          // Nach oben nicht begrenzen: Zu hohe Kacheln würden unten
          // herausragen, und das Raster scrollt hier nicht.
          best = GridFit(columns, math.max(0.6, tileWidth / tileHeight));
        }
      }
    }
    if (bestExtent >= minTileExtent) return best;

    final columns = math.max(2, ((width + spacing) / (compactTileWidth + spacing)).floor());
    final tileWidth = (width - (columns - 1) * spacing) / columns;
    return GridFit(columns, (tileWidth / compactTileHeight).clamp(0.6, 2.0), scrolls: true);
  }
}

class ArticleTile extends StatelessWidget {
  final Article article;

  const ArticleTile({super.key, required this.article});

  @override
  Widget build(BuildContext context) {
    final depositActive = context.select<CatalogProvider, bool>((c) => c.depositCents > 0);
    return _Tile(
      art: ArticleArt.of(article),
      title: article.name,
      subtitle: article.hasDeposit && depositActive
          ? '${formatCents(article.priceCents)} + Pfand'
          : formatCents(article.priceCents),
      count: (cart) => cart.countOf(article.id),
      onTap: () => context
          .read<CartProvider>()
          .addArticle(article, quantity: context.read<QuantityProvider>().take()),
      onLongPress: () => context.read<CartProvider>().removeLastOf(article.id),
    );
  }
}

/// Kachel für die Pfandrückgabe: legt einen Minusposten in Höhe des
/// aktuellen Pfandwerts in den Warenkorb.
class DepositReturnTile extends StatelessWidget {
  const DepositReturnTile({super.key});

  static int _depositReturns(CartProvider cart) => cart.depositReturnCount;

  @override
  Widget build(BuildContext context) {
    final deposit = context.select<CatalogProvider, int>((c) => c.depositCents);
    return _Tile(
      art: kDepositArt,
      title: 'Pfandrückgabe',
      subtitle: formatCents(-deposit),
      count: _depositReturns,
      onTap: () => context
          .read<CartProvider>()
          .addDepositReturn(quantity: context.read<QuantityProvider>().take()),
      onLongPress: context.read<CartProvider>().removeLastDepositReturn,
    );
  }
}

/// Kachel für Beträge außerhalb des Sortiments (Spende, Los, Rabatt …).
class FreeAmountTile extends StatelessWidget {
  const FreeAmountTile({super.key});

  Future<void> _add(BuildContext context) async {
    final cart = context.read<CartProvider>();
    final quantity = context.read<QuantityProvider>();
    final result = await askFreeAmount(context);
    if (result == null) return;
    cart.addFreeAmount(result.label, result.cents, quantity: quantity.take());
  }

  static int _freeAmounts(CartProvider cart) => cart.freeAmountCount;

  @override
  Widget build(BuildContext context) {
    return _Tile(
      art: kFreeAmountArt,
      title: 'Freier Betrag',
      subtitle: 'Betrag eingeben',
      count: _freeAmounts,
      onTap: () => _add(context),
      onLongPress: context.read<CartProvider>().removeLastFreeAmount,
    );
  }
}

/// Kachel mit Bild, Name und Preis. Hört selbst auf den Warenkorb: Die
/// Kachel wird nur neu gebaut, wenn sie aktiv wird oder nicht mehr aktiv ist,
/// bei jedem weiteren Tipp nur die Zahl oben rechts.
class _Tile extends StatelessWidget {
  final ArticleArt art;
  final String title;
  final String subtitle;

  /// Liest die Menge dieser Kachel aus dem Warenkorb.
  final int Function(CartProvider cart) count;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _Tile({
    required this.art,
    required this.title,
    required this.subtitle,
    required this.count,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected = context.select<CartProvider, bool>((c) => count(c) > 0);
    final foreground = selected ? scheme.onPrimaryContainer : scheme.onSurface;

    return Material(
      color: selected ? scheme.primaryContainer : scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () {
          tapFeedback();
          onTap();
        },
        onLongPress: selected
            ? () {
                tapFeedback();
                onLongPress();
              }
            : null,
        child: Stack(
          children: [
            // Feste Anteile für Bild und Text; beides verkleinert sich bei
            // kleinen Kacheln oder großer Systemschrift, statt überzulaufen.
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 5, child: ArticleArtView(art)),
                    const SizedBox(height: 4),
                    Expanded(
                      flex: 3,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              style: theme.textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.bold, color: foreground),
                            ),
                            Text(
                              subtitle,
                              style: theme.textTheme.bodyMedium?.copyWith(color: foreground),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (selected) Positioned(top: 8, right: 8, child: _CountBadge(count: count)),
          ],
        ),
      ),
    );
  }
}

/// Menge oben rechts auf einer aktiven Kachel.
class _CountBadge extends StatelessWidget {
  final int Function(CartProvider cart) count;

  const _CountBadge({required this.count});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final value = context.select<CartProvider, int>(count);
    return CircleAvatar(
      radius: 16,
      backgroundColor: scheme.primary,
      // Vierstellige Mengen verkleinern statt umbrechen.
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '$value',
            style: TextStyle(color: scheme.onPrimary, fontWeight: FontWeight.bold),
          ),
        ),
      ),
    );
  }
}
