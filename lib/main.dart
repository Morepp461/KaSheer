import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'data/local_database.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final database = LocalDatabase();
  await database.initialize();
  runApp(
    ProviderScope(
      overrides: [localDatabaseProvider.overrideWithValue(database)],
      child: const KaSheerApp(),
    ),
  );
}
