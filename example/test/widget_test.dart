import 'package:flutter_nop_example/app_state.dart';
import 'package:flutter_nop_example/router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('navigates to detail and toggles the log panel', (tester) async {
    Routes.init(newInstance: true, updateLocation: true);
    await tester.pumpWidget(const ExampleApp());
    await tester.pumpAndSettle();

    expect(find.textContaining('Logs ('), findsOneWidget);

    await tester.tap(find.text('Open detail 42'));
    await tester.pumpAndSettle();
    expect(find.text('Detail 42'), findsOneWidget);

    await tester.tap(find.textContaining('Logs ('));
    await tester.pumpAndSettle();
    expect(find.textContaining('Event log'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('collapse-log')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Event log'), findsNothing);
  });
}
