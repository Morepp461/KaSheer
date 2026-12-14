import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kasheer/app.dart';
import 'package:kasheer/data/local_database.dart';

class _FakeLocalDatabase extends LocalDatabase {
  @override
  Future<List<Map<String, Object?>>> listBusinesses() async => [];
}

void main() {
  testWidgets('KaSheer shows first-run business setup', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localDatabaseProvider.overrideWithValue(_FakeLocalDatabase()),
        ],
        child: const KaSheerApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mulai dengan bisnis pertama'), findsOneWidget);
    expect(find.text('Buat bisnis'), findsOneWidget);
  });
}
