import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every provider below reads [trigger] in its factory. That is the only
/// dependency edge left, and it is explicit: a provider no longer receives a
/// ref, and an instance's own `watchProvider(this)` never rebuilds it, so the
/// factory is the only place a recreate edge can be declared.
late ValueListenableRefMixin<int> trigger;

var trackedDisposed = 0;

/// A [ProviderBase] used to pin down its two rules: it is replaced by a rebuild
/// like a value object, and with no reader it is dropped on the spot.
final class Tracked extends ProviderBase {
  @override
  void onDispose() => trackedDisposed++;
}

/// Value object with structural equality, to tell `identical` apart from `==`.
final class V {
  V(this.v);
  final int v;

  @override
  bool operator ==(Object other) => other is V && other.v == v;

  @override
  int get hashCode => v.hashCode;
}

/// 一个活到整个文件的读者：边挂在 ref 上，ref 没人持有边就没了。
final _reader = Ref();
Ref anon() => _reader;

/// Drains the microtask queue, including follow-up hops between providers.
Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  late Object cached;
  late bool equalByValue;
  late int value;

  InstanceCreator<Object> newDerived() {
    return InstanceCreator<Object>((ref) {
      // The edge that makes the recreate cascade reach this provider.
      trigger.watchRef(ref);
      return equalByValue ? V(value) : cached;
    });
  }

  setUp(() {
    trigger = ValueNotifierRef(0);
    value = 0;
    equalByValue = false;
    cached = Object();
  });

  test('重建后拿到同一个对象，不通知依赖', () async {
    final creator = newDerived();

    var notified = 0;
    final ref = Ref(onChanged: () => notified++);

    final first = creator.watchRef(ref);

    trigger.value = 1;
    await settle();
    expect(notified, 0);

    // A read still hands out the object that was on the slot the whole time.
    expect(identical(creator.watchRef(anon()), first), isTrue);

    // The rebuilt object differs for real: the new one has to be announced.
    cached = Object();
    trigger.value = 2;
    await settle();
    expect(notified, 1);
    expect(identical(creator.watchRef(anon()), cached), isTrue);
  });

  test('重建后对象相等（==）时，也不通知依赖', () async {
    equalByValue = true;
    final creator = newDerived();

    var notified = 0;
    final ref = Ref(onChanged: () => notified++);

    creator.watchRef(ref);
    trigger.value = 1;
    await settle();
    expect(notified, 0);

    // Equal by value but a different object: still no notify.
    value = 0;
    trigger.value = 2;
    await settle();
    expect(notified, 0);

    // A different value must reach the dependents.
    value = 1;
    trigger.value = 3;
    await settle();
    expect(notified, 1);
  });

  test('ProviderBase 也重建：依赖变更换实例，旧的走 onDispose', () async {
    final creator = InstanceCreator<Tracked>((ref) {
      trigger.watchRef(ref);
      return Tracked();
    });
    trackedDisposed = 0;
    var notified = 0;
    final ref = Ref(onChanged: () => notified++);

    final first = creator.watchRef(ref);

    trigger.value = 1;
    await settle();
    expect(trackedDisposed, 1);
    expect(notified, 1);

    final second = creator.watchRef(ref);
    expect(identical(second, first), isFalse);
    expect(first.mounted, isFalse);
    expect(first.isClosed, isTrue);
    expect(second.mounted, isTrue);
  });

  test('没有读者时依赖变更立刻释放，下次读重建', () {
    final creator = InstanceCreator<Tracked>((ref) {
      trigger.watchRef(ref);
      return Tracked();
    });
    trackedDisposed = 0;
    final ref = Ref();
    final first = creator.watchRef(ref);
    expect(first.mounted, isTrue);

    // The last reader leaves: the slot only enters the grace window.
    ref.dispose();
    expect(trackedDisposed, 0);

    // Now nobody is registered, so the dependency change drops the object at
    // once instead of waiting for the dispose timer.
    trigger.value = 1;
    expect(trackedDisposed, 1);
    expect(first.mounted, isFalse);

    final second = creator.read();
    expect(identical(first, second), isFalse);
  });

  test('provider 之间通过工厂 ref 建立依赖', () async {
    final leafTrigger = ValueNotifierRef(0);
    final leaf = InstanceCreator<int>((ref) => leafTrigger.watchRef(ref));
    final derived = InstanceCreator<int>((ref) => leaf.watchRef(ref) * 10);

    final ref = anon();
    expect(derived.watchRef(ref), 0);

    leafTrigger.value = 2;
    await settle();
    expect(derived.watchRef(anon()), 20);
  });

  test('带回调的读者会收到重建通知', () async {
    final creator = newDerived();

    var notified = 0;
    final ref = Ref(onChanged: () => notified++);
    creator.watchRef(ref);

    // Same object: the comparison swallows the rebuild, the reader stays quiet.
    trigger.value = 1;
    await settle();
    expect(notified, 0);

    // A real change reaches the reader as well.
    cached = Object();
    trigger.value = 2;
    await settle();
    expect(notified, 1);
  });

  test('同一轮多次依赖变化只重建一次', () async {
    final a = ValueNotifierRef(0);
    final b = ValueNotifierRef(0);
    var builds = 0;
    final creator = InstanceCreator<int>((ref) {
      builds++;
      return a.watchRef(ref) + b.watchRef(ref);
    });
    var notified = 0;
    final ref = Ref(onChanged: () => notified++);

    expect(creator.watchRef(ref), 0);
    expect(builds, 1);

    a.value = 1;
    b.value = 2;
    a.value = 3;
    expect(builds, 1, reason: 'rebuild waits for the microtask');
    expect(notified, 0);

    await settle();
    expect(builds, 2);
    expect(notified, 1);
    expect(creator.watchRef(anon()), 5);
  });
}
