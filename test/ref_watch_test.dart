import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ref.watch 用调用方的 ref 读 provider，上游变化能回到它', () {
    final trigger = ValueNotifierRef(0);
    final creator = InstanceCreator<int>((ref) {
      trigger.hold(ref);
      return trigger.value;
    });

    var notified = 0;
    final probe = Ref.providerRef(onChanged: () => notified++);

    final handle = probe.watch(creator.get());
    expect(handle.ref, same(probe));
    expect(handle.value, 0);

    trigger.value = 7;
    expect(notified, greaterThan(0));
  });
}
