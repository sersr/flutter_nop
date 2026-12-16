import 'package:flutter/widgets.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

final class Box {
  Box(this.value);
  final int value;
}

void main() {
  testWidgets('provider 通过 watch(ref) 读 notifier，值变化后重建并刷新元素', (tester) async {
    final notifier = StrongValueNotifier(0);
    var created = 0;
    final creator = InstanceCreator<Box>((ref) {
      created++;
      return Box(ValueListenableRef<int>(notifier).watch(ref));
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
    // Dependency rebuilds are coalesced into a microtask; the first pump
    // drains it and the second draws the element it rebuilt.
    await tester.pump();
    await tester.pump();
    expect(created, 2, reason: 'provider should rebuild');
    expect(find.text('1'), findsOneWidget);

    // Let the weak-holder grace window expire so no timer outlives the test.
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('watch(ref) 也刷新元素', (tester) async {
    final notifier = StrongValueNotifier(0);
    var created = 0;
    final creator = InstanceCreator<Box>((ref) {
      created++;
      return Box(ValueListenableRef<int>(notifier).watch(ref));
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
    await tester.pump();
    expect(find.text('1'), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('元素卸载后发布不会并发修改 childRef 的元素表', (tester) async {
    final node = ValueNotifierRef(0);

    await tester.pumpWidget(
      Ns((context, ref) {
        final v = node.watch(context);
        return Text('$v', textDirection: TextDirection.ltr);
      }),
    );
    expect(find.text('0'), findsOneWidget);

    // The element is gone, but its entry only leaves the childRef's map on GC
    // or on the next publish, which must survive dropping it mid-walk.
    await tester.pumpWidget(const SizedBox());

    node.value = 1;
    node.value = 2;

    expect(tester.takeException(), isNull);
  });
}
