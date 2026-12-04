import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:v2connect/main.dart';

void main() {
  testWidgets('V2connect NetMod-style 400x700 renders all rail screens & dialogs cleanly',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const V2ConnectApp());
    expect(find.text('V2connect'), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('PING'), findsOneWidget);

    // 1. Logs screen
    await tester.tap(find.byIcon(Icons.article_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Log'), findsOneWidget);

    // 2. IP Geo Lookup screen
    await tester.tap(find.byIcon(Icons.location_on_outlined));
    await tester.pumpAndSettle();
    expect(find.text('IP Geo Lookup'), findsOneWidget);

    // 3. Host to IP modal popup
    await tester.tap(find.byIcon(Icons.dns_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Host to IP'), findsOneWidget);
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();

    // 4. Host Checker screen
    await tester.tap(find.byIcon(Icons.cloud_done_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Host Checker'), findsOneWidget);

    // 5. Payload & Replacer screen
    await tester.tap(find.byIcon(Icons.terminal_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Payload & Replacer'), findsOneWidget);

    // 6. .vc & Subscriptions screen
    await tester.tap(find.byIcon(Icons.shield_outlined));
    await tester.pumpAndSettle();
    expect(find.text('.vc & Subscriptions'), findsOneWidget);

    // 7. Settings & Routing screen
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Settings & Routing'), findsOneWidget);

    // 8. Back to Home + test search bar + delete ALL configs including the last one
    await tester.tap(find.byIcon(Icons.home_rounded));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.search_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.search_off_rounded));
    await tester.pumpAndSettle();

    // Delete every visible profile including the very last remaining one
    while (find.byIcon(Icons.delete_rounded).evaluate().isNotEmpty) {
      await tester.tap(find.byIcon(Icons.delete_rounded).first);
      await tester.pumpAndSettle();
    }
    expect(find.text('No configs yet'), findsOneWidget);

    // 9. Open Add Config protocol picker -> SSH editor
    await tester.tap(find.byIcon(Icons.note_add_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SSH'));
    await tester.pumpAndSettle();
    expect(find.text('Add Config (SSH)'), findsOneWidget);
    expect(find.text('Configure Proxy & Payload'), findsOneWidget);
  });
}
