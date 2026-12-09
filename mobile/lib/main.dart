import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'state/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationDocumentsDirectory();
  final db = LocalDb.open(p.join(dir.path, 'fieldbook.db'));
  final prefs = await SharedPreferences.getInstance();
  runApp(
    ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        sessionStoreProvider.overrideWithValue(PrefsSessionStore(prefs)),
      ],
      child: const FieldBookApp(),
    ),
  );
}
