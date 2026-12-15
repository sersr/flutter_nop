import 'package:flutter/widgets.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('mount(ref) 不该订阅当前 build 作用域', (tester) async {
    final src = 0.val;
    var changed = 0;
    final owner = Object();
    final ref = Ref.providerRef(owner: owner, onChanged: () => changed++);
    var builds = 0;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ((BuildContext context) {
          builds++;
          src.watch(ref);
          return Text('builds=$builds');
        }).ns,
      ),
    );
    expect(builds, 1);

    src.value = 1;
    await tester.pump();
    // ignore: avoid_print
    print('changed=$changed builds=$builds');
    expect(changed, 1, reason: 'explicit ref should be invalidated');
    expect(builds, 1, reason: 'mount(ref) 只挂 ref，不该让元素重建');

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('mount(ref) 在派生节点里是否多挂一条边', (tester) async {
    final src = 0.val;
    var changed = 0;
    final owner = Object();
    final ref = Ref.providerRef(owner: owner, onChanged: () => changed++);
    var computes = 0;

    final node = ((Ref r) {
      computes++;
      return src.watch(ref);
    }).val;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ((BuildContext context) => Text('${node.value}')).ns,
      ),
    );

    src.value = 1;
    await tester.pump();
    await tester.pump();
    // ignore: avoid_print
    print('node changed=$changed computes=$computes');

    await tester.pumpWidget(const SizedBox());
  });
}