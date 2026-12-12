import 'package:flutter/widgets.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

final class Box {
  Box(this.value);
  final int value;
}

void main() {
  testWidgets('provider 通过 hold(ref) 读 notifier，值变化后重建并刷新元素', (tester) async {
    final notifier = StrongValueNotifier(0);
    var created = 0;
    final creator = InstanceCreator<Box, void>((ref) {
      created++;
      return Box(ValueListenableRef<int>(notifier).hold(ref));
    });

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Builder(
          builder: (context) => Text('${creator.watch(context).value}'),
        ),
      ),
    );

    expect(find.text('0'), findsOneWidget);
    expect(created, 1);

    notifier.value = 1;
    await tester.pump();
    expect(created, 2, reason: 'provider should rebuild');
    expect(find.text('1'), findsOneWidget);

    // Let the weak-holder grace window expire so no timer outlives the test.
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('ProviderHandle.watch 也刷新元素', (tester) async {
    final notifier = StrongValueNotifier(0);
    var created = 0;
    final creator = InstanceCreator<Box, void>((ref) {
      created++;
      return Box(ValueListenableRef<int>(notifier).hold(ref));
    });
    final handle = creator.get();

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Builder(
          builder: (context) => Text('${handle.watch(context).value}'),
        ),
      ),
    );

    expect(find.text('0'), findsOneWidget);
    expect(created, 1);

    notifier.value = 1;
    await tester.pump();
    expect(find.text('1'), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
  });
}
