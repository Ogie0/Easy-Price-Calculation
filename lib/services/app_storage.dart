import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/article.dart';

/// Speichert Sortiment (Preise, Sichtbarkeit, Pfand, eigene Positionen),
/// Pfandwert und Darstellung lokal auf dem Gerät, damit alles einen Neustart
/// übersteht.
class AppStorage {
  /// Wartet nicht auf das Schreiben. Ein Fehler dabei soll die Kasse nicht
  /// stören, der Wert gilt dann nur bis zum nächsten Neustart.
  static void inBackground(Future<void>? write) => unawaited(_logErrors(write));

  static Future<void> _logErrors(Future<void>? write) async {
    try {
      await write;
    } on Object catch (e) {
      debugPrint('Speichern fehlgeschlagen: $e');
    }
  }

  static const _articlesKey = 'articles_v2';
  static const _depositKey = 'deposit_cents';
  static const _themeModeKey = 'theme_mode';
  static const _swipeTabsKey = 'swipe_tabs';
  static const _showImagesKey = 'show_images';
  static const _pendingImageKey = 'pending_image_article';
  static const _setupHintKey = 'setup_hint_dismissed';

  /// Ältere Versionen haben nur die Preise einzeln gespeichert.
  static const _legacyPricePrefix = 'price_cents_';

  final SharedPreferences _prefs;

  AppStorage(this._prefs);

  static Future<AppStorage> open() async =>
      AppStorage(await SharedPreferences.getInstance());

  /// Wert vom erwarteten Typ oder null. Ein unerwarteter Typ (beschädigter
  /// Speicher) darf den Start der App nicht verhindern.
  T? _read<T>(String key) {
    final value = _prefs.get(key);
    return value is T ? value : null;
  }

  int? _readCents(String key) {
    final cents = _read<int>(key);
    return cents != null && Article.isValidAmount(cents) ? cents : null;
  }

  int? loadDeposit() => _readCents(_depositKey);

  /// Gespeichertes Sortiment oder null, wenn noch nichts gespeichert wurde
  /// (oder die Daten unlesbar sind). Einzelne unlesbare Einträge werden
  /// übersprungen, damit nicht das ganze Sortiment verloren geht.
  List<Article>? loadArticles() {
    final raw = _read<String>(_articlesKey);
    if (raw == null) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (decoded is! List) return null;
    final articles = <Article>[];
    for (final entry in decoded) {
      try {
        final article = Article.fromJson((entry as Map).cast<String, Object?>());
        if (article.isValid) articles.add(article);
      } on Object {
        // Unlesbarer Eintrag: überspringen.
      }
    }
    return articles;
  }

  int? loadLegacyPrice(String articleId) => _readCents('$_legacyPricePrefix$articleId');

  Future<void> saveDeposit(int cents) => _prefs.setInt(_depositKey, cents);

  Future<void> saveArticles(List<Article> articles) =>
      _prefs.setString(_articlesKey, jsonEncode([for (final a in articles) a.toJson()]));

  /// Name des gewählten ThemeMode (`system`, `light`, `dark`) oder null.
  String? loadThemeMode() => _read<String>(_themeModeKey);

  Future<void> saveThemeMode(String name) => _prefs.setString(_themeModeKey, name);

  bool? loadSwipeTabs() => _read<bool>(_swipeTabsKey);

  Future<void> saveSwipeTabs(bool value) => _prefs.setBool(_swipeTabsKey, value);

  bool? loadShowImages() => _read<bool>(_showImagesKey);

  Future<void> saveShowImages(bool value) => _prefs.setBool(_showImagesKey, value);

  /// Ob der Hinweis „Sortiment übernehmen“ auf einem neuen Gerät weggeklickt
  /// wurde.
  bool loadSetupHintDismissed() => _read<bool>(_setupHintKey) ?? false;

  Future<void> saveSetupHintDismissed() => _prefs.setBool(_setupHintKey, true);

  /// Eigene Fotos im Browser (iPhone), Base64-kodiert, je Foto ein Eintrag.
  static const _photoPrefix = 'photo_';

  String? loadPhoto(String key) => _read<String>('$_photoPrefix$key');

  Future<void> savePhoto(String key, String base64) async {
    if (!await _prefs.setString('$_photoPrefix$key', base64)) {
      throw StateError('Foto konnte nicht gespeichert werden');
    }
  }

  Future<void> deletePhoto(String key) => _prefs.remove('$_photoPrefix$key');

  /// Artikel, für den gerade ein Foto ausgewählt wird (sonst null).
  String? loadPendingImage() => _read<String>(_pendingImageKey);

  Future<void> savePendingImage(String? articleId) => articleId == null
      ? _prefs.remove(_pendingImageKey)
      : _prefs.setString(_pendingImageKey, articleId);
}
