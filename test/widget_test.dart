import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/main.dart';

void main() {
  testWidgets('app boots to the empty state', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = ServerStore();
    await tester.pumpWidget(CodeviewApp(store: store));
    await tester.pumpAndSettle();

    expect(find.text('No servers yet'), findsOneWidget);
    expect(find.text('Add server'), findsOneWidget);
  });
}
