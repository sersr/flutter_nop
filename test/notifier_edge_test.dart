import 'package:flutter/foundation.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

/// The reading rule, pinned: only an element build records a `.value` edge,
/// `watchRef(ref)` names the reader itself, and a derived node is only as alive as
/// the refs it was read through.
/// 一个活到整个文件的读者：边挂在 ref 上，ref 没人持有边就没了。
final _reader = Ref();
Ref reader() => _reader;

void main() {
  test('工厂里 watchRef(ref) 建边，裸 .value 不建边', () async {
    final trigger = ValueNotifierRef(0);
    var created = 0;
    final creator = InstanceCreator<int>((ref) {
      created++;
      return trigger.watchRef(ref);
    });

    final ref = reader();
    expect(creator.watchRef(ref), 0);
    expect(created, 1);

    trigger.value = 1;
    await Future<void>.delayed(Duration.zero);
    expect(created, 2, reason: '`watchRef(ref)` inside a factory subscribes');
    expect(creator.watchRef(reader()), 1);
  });

  test('工厂里裸 .value 不建边', () {
    final trigger = ValueNotifierRef(0);
    var created = 0;
    final creator = InstanceCreator<int>((ref) {
      created++;
      return trigger.value;
    });

    expect(creator.watchRef(reader()), 0);
    expect(created, 1);

    trigger.value = 1;
    expect(created, 1, reason: 'a bare `.value` in a factory declares nothing');
    expect(creator.watchRef(reader()), 0);
  });

  test('watchRef(ref) 建边，依赖变更重建', () async {
    final trigger = ValueNotifierRef(0);
    var created = 0;
    final creator = InstanceCreator<int>((ref) {
      created++;
      return trigger.watchRef(ref);
    });

    final ref = reader();
    expect(creator.watchRef(ref), 0);

    trigger.value = 1;
    await Future<void>.delayed(Duration.zero);
    expect(created, 2);
    expect(creator.watchRef(reader()), 1);
  });

  test('.al 对同一个源只给一个节点', () {
    final source = ValueNotifier(0);
    expect(identical(source.al, source.al), isTrue);
    expect(identical(ValueListenableRef<int>(source), source.al), isTrue);
  });

  test('NotifierRef 首读同步计算，上游变化后重算', () {
    final a = ValueNotifierRef(1);
    final b = ValueNotifierRef(2);
    final sum = ((Ref ref) => a.watchRef(ref) + b.watchRef(ref)).val;

    // The first read must not hand a null to the non-nullable getter.
    expect(sum.value, 3);

    a.value = 10;
    expect(sum.value, 12);

    // Read through a ref: the node now holds an edge and republishes.
    var published = 0;
    final ref = Ref(onChanged: () => published++);
    expect(sum.watchRef(ref), 12);

    b.value = 5;
    expect(sum.value, 15);
    expect(published, 1);

    sum.dispose();
  });

  test('NotifierRefAsync 用 microtask 计算，valueAsync 给出结果', () async {
    final source = ValueNotifierRef(2);
    final doubled = ((Ref ref) async => source.watchRef(ref) * 2).val;

    expect(await doubled.valueAsync, 4);
    source.value = 3;
    expect(await doubled.valueAsync, 6);

    doubled.dispose();
  });
}
