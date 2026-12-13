import 'package:flutter_nop/change_notifier.dart';
import 'package:flutter_test/flutter_test.dart';

class RefreshProbe extends ProviderBase {
  var hits = 0;
  @override
  void onRefresh() => hits++;
}

void main() {
  test('creator.refresh 重建值产物，先跑 onRefresh 再通知读者', () {
    var created = 0;
    final creator = InstanceCreator<RefreshProbe>((ref) {
      created++;
      return RefreshProbe();
    });
    var notified = 0;
    final r = Ref.providerRef(onChanged: () => notified++);

    final first = creator.hold(r).value;
    expect(created, 1);

    creator.refresh();

    expect(created, 2);
    expect(first.hits, 1);
    expect(notified, greaterThan(0));

    final next = creator.hold(r).value;
    expect(identical(first, next), isFalse);
    expect(next.hits, 0);
  });

  test('creator.refresh 对 node 产物仍然是空操作', () {
    var created = 0;
    final creator = InstanceCreator<ValueNotifierRef<int>>((ref) {
      created++;
      return ValueNotifierRef(0)..hold(ref);
    });

    final node = creator.hold(Ref.weakRef()).value;
    creator.refresh();

    expect(created, 1);
    expect(identical(creator.read(), node), isTrue);
  });

  test('InstanceManager.refresh 只重建有实例的 creator', () {
    var liveCreated = 0;
    final live = InstanceCreator<RefreshProbe>((ref) {
      liveCreated++;
      return RefreshProbe();
    });
    var idleCreated = 0;
    final idle = InstanceCreator<RefreshProbe>((ref) {
      idleCreated++;
      return RefreshProbe();
    });

    live.hold(Ref.weakRef()).value;
    expect(InstanceManager.creators.contains(live), isTrue);
    expect(InstanceManager.creators.contains(idle), isFalse);

    InstanceManager.refresh();

    expect(liveCreated, 2);
    expect(idleCreated, 0);
  });
}
