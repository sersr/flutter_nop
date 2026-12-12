import 'package:flutter/widgets.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('node 产物只创建一次，写入不触发重建', () {
    var created = 0;
    final creator = InstanceCreatorParams<ValueNotifierRef<int>, int>((ref) {
      created++;
      return ValueNotifierRef(ref.params)..hold(ref);
    });

    final node = creator.hold(Ref.weakRef(), 1).value;
    expect(created, 1);
    expect(node.value, 1);

    for (var i = 2; i < 6; i++) {
      node.value = i;
    }

    expect(created, 1);
    expect(node.value, 5);
    expect(identical(creator.read(1), node), isTrue);
    expect(identical(creator.hold(Ref.weakRef(), 1).value, node), isTrue);
  });

  test('node 产物的 refresh 不会重建', () {
    var created = 0;
    final creator = InstanceCreator<ValueNotifierRef<int>, void>((ref) {
      created++;
      return ValueNotifierRef(0)..hold(ref);
    });

    final node = creator.hold(Ref.weakRef()).value;
    creator.refresh();
    expect(created, 1);
    expect(identical(creator.read(), node), isTrue);
  });

  test('工厂里误 hold 自身 ref 不会留下自依赖', () {
    final creator = InstanceCreator<ValueNotifierRef<int>, void>(
      (ref) => ValueNotifierRef(0)..hold(ref),
    );
    final node = creator.read();
    expect(node.hasDependents, isFalse);
  });

  testWidgets('node 的 .value 仍自动订阅，且只重建一次', (tester) async {
    var created = 0;
    final creator = InstanceCreator<ValueNotifierRef<int>, void>((ref) {
      created++;
      return ValueNotifierRef(0)..hold(ref);
    });

    var builds = 0;
    await tester.pumpWidget(
      Ns((context, ref) {
        builds++;
        final v = creator.hold(ref).value;
        return Text('${v.value}', textDirection: TextDirection.ltr);
      }),
    );
    expect(builds, 1);

    final node = creator.read();
    node.value = 9;
    await tester.pump();

    expect(builds, 2);
    expect(created, 1);
    expect(identical(creator.read(), node), isTrue);

    // 收尾：卸掉元素，让 slot 的 grace timer 走完。
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('有 ref 时跨 grace 不释放', (tester) async {
    var created = 0;
    final creator = InstanceCreator<ValueNotifierRef<int>, void>((ref) {
      created++;
      return ValueNotifierRef(0);
    });

    final ref = Ref.providerRef(onChanged: () {});
    final node = creator.hold(ref).value;
    expect(created, 1);

    await tester.pump(const Duration(seconds: 10));

    expect(created, 1);
    expect(identical(creator.hold(ref).value, node), isTrue);
  });

  testWidgets('最后一个 ref 离开后过 grace 释放，再读会重建', (tester) async {
    var created = 0;
    final creator = InstanceCreator<ValueNotifierRef<int>, void>((ref) {
      created++;
      return ValueNotifierRef(0);
    });

    final ref = Ref.providerRef(onChanged: () {});
    final node = creator.hold(ref).value;
    expect(created, 1);

    ref.dispose();
    await tester.pump(const Duration(seconds: 6));

    final nextRef = Ref.providerRef(onChanged: () {});
    final next = creator.hold(nextRef).value;
    expect(created, 2);
    expect(identical(next, node), isFalse);

    // 收尾：让新 slot 也走完自己的 grace，别留下 timer。
    nextRef.dispose();
    await tester.pump(const Duration(seconds: 6));
  });
}
