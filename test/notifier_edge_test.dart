import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

/// The reading rule, pinned: `.value` inside a scope records the edge,
/// `hold(ref)` names the reader itself, and a derived node is only as alive as
/// the refs it was read through.
void main() {
  test('工厂里 .value 自动建边，作用域外仍可显式 hold', () {
    final trigger = ValueNotifierRef(0);
    var created = 0;
    final creator = InstanceCreator<int, void>((ref) {
      created++;
      return trigger.value;
    });

    final ref = Ref.weakRef();
    expect(creator.hold(ref).value, 0);
    expect(created, 1);

    trigger.value = 1;
    expect(created, 2, reason: '`.value` inside a factory should subscribe');
    expect(creator.hold(Ref.weakRef()).value, 1);
  });

  test('hold(ref) 建边，依赖变更重建', () {
    final trigger = ValueNotifierRef(0);
    var created = 0;
    final creator = InstanceCreator<int, void>((ref) {
      created++;
      return trigger.hold(ref);
    });

    final ref = Ref.weakRef();
    expect(creator.hold(ref).value, 0);

    trigger.value = 1;
    expect(created, 2);
    expect(creator.hold(Ref.weakRef()).value, 1);
  });

  test('.al 对同一个源只给一个节点', () {
    final source = StrongValueNotifier(0);
    expect(identical(source.al, source.al), isTrue);
    expect(identical(ValueListenableRef<int>(source), source.al), isTrue);
  });

  test('NotifierRef 首读同步计算，上游变化后重算', () {
    final a = ValueNotifierRef(1);
    final b = ValueNotifierRef(2);
    final sum = ((Ref ref) => a.hold(ref) + b.hold(ref)).val;

    // The first read must not hand a null to the non-nullable getter.
    expect(sum.value, 3);

    a.value = 10;
    expect(sum.value, 12);

    // Read through a ref: the node now holds an edge and republishes.
    final ref = Ref.weakRef();
    var published = 0;
    ref.addListener(() => published++);
    expect(sum.hold(ref), 12);

    b.value = 5;
    expect(sum.value, 15);
    expect(published, 1);

    sum.dispose();
  });

  test('NotifierRefAsync 用 microtask 计算，valueAsync 给出结果', () async {
    final source = ValueNotifierRef(2);
    final doubled = ((Ref ref) async => source.hold(ref) * 2).val;

    expect(await doubled.valueAsync, 4);
    source.value = 3;
    expect(await doubled.valueAsync, 6);

    doubled.dispose();
  });
}
