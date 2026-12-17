import 'package:flutter/foundation.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

/// The reading rule, pinned: only an element build records a `.value` edge,
/// `watchRef(ref)` names the reader itself, and a derived node is only as alive as
/// the refs it was read through.
/// 一个活到整个文件的读者：边挂在 ref 上，ref 没人持有边就没了。
void main() {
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

  test('ChangeNotifierRef 转发父通知并在 dispose 后解绑', () {
    final source = _TestNotifier();
    final node = ChangeNotifierRef(source);
    var changed = 0;
    final ref = Ref(onChanged: () => changed++);

    expect(node.watchRef(ref), same(source));

    source.bump();
    expect(changed, 1);

    node.dispose();
    source.bump();
    expect(changed, 1);
    ref.dispose();
  });
}

final class _TestNotifier extends ChangeNotifier {
  void bump() => notifyListeners();
}
