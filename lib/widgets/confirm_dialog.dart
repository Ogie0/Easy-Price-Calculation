import 'package:flutter/material.dart';

/// Sicherheitsabfrage mit „Abbrechen“ und [action]. Liefert true nur, wenn
/// bestätigt wurde. [destructive] färbt den Button in der Fehlerfarbe.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  Key? actionKey,
  bool destructive = false,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      return AlertDialog(
        // Kleines Display oder große Schrift: scrollen statt überlaufen.
        scrollable: true,
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            key: actionKey,
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      );
    },
  );
  return confirmed ?? false;
}
