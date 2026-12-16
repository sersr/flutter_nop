import 'package:flutter/widgets.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
