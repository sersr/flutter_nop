import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('普通 notifier 的 refresh 重播当前值', () {
    final v = ValueNotifierRef(1);
    final ref = Ref.weakRef();
    var published = 0;
    ref.addListener(() => published++);

    expect(v.watch(ref), 1);
    v.refresh();
    expect(published, 1, reason: 'refresh 只重播，不改值');
    expect(v.value, 1);
  });

  test('computed 节点 refresh 强制重算并通知读者', () async {
    final a = ValueNotifierRef(1);
    var runs = 0;
    final node = ((Ref ref) {
      runs++;
      return a.watch(ref) + 1;
    }).val;

    final ref = Ref.weakRef();
    var published = 0;
    ref.addListener(() => published++);
    expect(node.watch(ref), 2);

    await pumpEventQueue();
    runs = 0;
    published = 0;

    node.refresh();
    await pumpEventQueue();

    expect(runs, 1, reason: 'refresh 必须真的重算一次');
    expect(node.value, 2);
    expect(published, greaterThan(0), reason: '重算后要通知读者');
  });
}
