import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/appearance_provider.dart';
import '../providers/cart_provider.dart';
import '../providers/catalog_provider.dart';
import '../theme.dart';
import '../utils/layout.dart';
import '../widgets/article_grid.dart';
import '../widgets/cart_panel.dart';
import '../widgets/checkout_panel.dart';
import '../widgets/club_logo.dart';
import '../widgets/quantity_bar.dart';
import 'catalog_share_screen.dart';
import 'faq_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin {
  /// Eigener Controller: Mit DefaultTabController meldet Flutter Fehler, wenn
  /// mitten im Wischen eine andere Seite geöffnet wird.
  late final _tabs = TabController(length: 2, vsync: this);

  late final _tabBar = TabBar(
    controller: _tabs,
    tabs: const [
      Tab(icon: Icon(Icons.restaurant), text: 'Speisen'),
      Tab(icon: Icon(Icons.local_bar), text: 'Getränke'),
    ],
  );

  /// Unter dieser Höhe (Handy quer im Browser; mehr bei großer Schrift) entfällt der Hinweis „Neues
  /// Gerät?“, damit Platz für die Kacheln bleibt.
  static const double _minHintHeight = 460;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final tablet = isTablet(context);
    final swipe = context.select<AppearanceProvider, bool>((a) => a.swipeTabs);

    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1, _SetupHint.maxTextScale);
    final showHint = catalog.showSetupHint &&
        MediaQuery.sizeOf(context).height >= _minHintHeight * scale;

    final tabView = TabBarView(
      controller: _tabs,
      physics: swipe ? null : const NeverScrollableScrollPhysics(),
      children: [
        ArticleGrid(articles: catalog.food, showFreeAmount: true),
        ArticleGrid(
          articles: catalog.drinks,
          showDepositReturn: catalog.depositCents > 0,
          showFreeAmount: true,
        ),
      ],
    );

    return _CloseGuard(
      child: Scaffold(
        // Hier gibt es keine Textfelder. Die Tastatur gehört zu einem Dialog
        // darüber und soll die Kacheln dahinter nicht zusammenschieben.
        resizeToAvoidBottomInset: false,
        appBar: AppBar(
          title: Row(
            children: [
              const ClubLogo(height: 40),
              const SizedBox(width: 12),
              // Langer Name: lieber etwas kleiner als abgeschnitten.
              const Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(kAppName),
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Hilfe & FAQ',
              icon: const Icon(Icons.help_outline),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const FaqScreen()),
              ),
            ),
            IconButton(
              tooltip: 'Einstellungen',
              icon: const Icon(Icons.settings),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
              ),
            ),
          ],
          // Auf dem Tablet sitzt die Tab-Leiste nur über den Kacheln.
          bottom: tablet ? null : _tabBar,
        ),
        body: tablet
            ? Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: Column(
                      children: [
                        Material(
                          color: Theme.of(context).appBarTheme.backgroundColor,
                          child: _tabBar,
                        ),
                        if (showHint) const _SetupHint(),
                        const QuantityBar(),
                        Expanded(child: tabView),
                      ],
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  const Expanded(flex: 3, child: CartPanel()),
                  const VerticalDivider(width: 1),
                  const Expanded(flex: 3, child: SafeArea(left: false, child: CheckoutPanel())),
                ],
              )
            : Column(
                children: [
                  if (showHint) const _SetupHint(),
                  const QuantityBar(),
                  Expanded(child: tabView),
                ],
              ),
        bottomNavigationBar: tablet ? null : const CartSummaryBar(),
      ),
    );
  }
}

/// Fragt nach, bevor die App mit gefülltem Warenkorb geschlossen wird. Hört
/// selbst auf den Warenkorb, damit nicht bei jedem ersten Tipp und jedem
/// Abschluss der ganze Bildschirm neu gebaut wird.
class _CloseGuard extends StatelessWidget {
  final Widget child;

  const _CloseGuard({required this.child});

  /// Schließt die App erst nach Bestätigung.
  Future<void> _confirmClose(BuildContext context) async {
    final close = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('App schließen?'),
        content: const Text('Im Warenkorb liegen noch Artikel. Sie gehen beim Schließen verloren.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Schließen'),
          ),
        ],
      ),
    );
    if (close ?? false) await SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final cartIsEmpty = context.select<CartProvider, bool>((c) => c.isEmpty);
    return PopScope(
      canPop: cartIsEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmClose(context));
      },
      child: child,
    );
  }
}

/// Hinweis auf einem neuen bzw. zurückgesetzten Gerät: Sortiment per
/// QR-Code oder aus einem Screenshot übernehmen.
class _SetupHint extends StatelessWidget {
  const _SetupHint();

  static const double maxTextScale = 1.3;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Text(
      'Neues Gerät? Preise und Sortiment per QR-Code oder Screenshot übernehmen.',
      style: TextStyle(color: scheme.onSecondaryContainer),
    );
    final button = TextButton(
      key: const ValueKey('setup-import'),
      onPressed: () => importCatalog(context),
      child: const Text('Übernehmen'),
    );
    final hint = Material(
      key: const ValueKey('setup-hint'),
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
        child: Row(
          children: [
            Icon(Icons.qr_code_2, color: scheme.onSecondaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // Wenig Platz (z. B. Tablet hochkant): Button unter den Text
                  // statt daneben.
                  final scale = MediaQuery.textScalerOf(context).scale(1);
                  final beside = constraints.maxWidth >= 250 * scale;
                  return Flex(
                    direction: beside ? Axis.horizontal : Axis.vertical,
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment:
                        beside ? CrossAxisAlignment.center : CrossAxisAlignment.end,
                    children: [if (beside) Expanded(child: text) else text, button],
                  );
                },
              ),
            ),
            IconButton(
              tooltip: 'Hinweis ausblenden',
              icon: const Icon(Icons.close),
              onPressed: context.read<CatalogProvider>().dismissSetupHint,
            ),
          ],
        ),
      ),
    );
    // Sehr große Systemschrift: Der Hinweis soll die Kacheln nicht verdrängen.
    return MediaQuery.withClampedTextScaling(maxScaleFactor: maxTextScale, child: hint);
  }
}
