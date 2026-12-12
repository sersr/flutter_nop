import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every provider below reads [trigger] in its factory/constructor. That is the
/// only dependency edge left: a provider no longer receives a ref, so notifier
/// reads (tracked by [NotifierMixin]'s zone) are what mark it dirty.
late ValueListanableRefMixin<int> trigger;

var trackedDisposed = 0;

/// A [ProviderBase] used to pin down the two rules that separate it from value
/// objects: it is never replaced, and with no reader it is dropped on the spot.
final class Tracked extends ProviderBase {
  Tracked() {
    trigger.value;
  }

  static int recreated = 0;

  @override
  void onReCreate() => recreated++;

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

void main() {
  late Object cached;
  late bool equalByValue;
  late int value;

  InstanceCreator<Object, void> newDerived() {
    return InstanceCreator<Object, void>((ref) {
      // The edge that makes the recreate cascade reach this provider.
      trigger.value;
      return equalByValue ? V(value) : cached;
    });
  }

  setUp(() {
    trigger = ValueNotifierRef(0);
    value = 0;
    equalByValue = false;
    cached = Object();
  });

  test('重建后拿到同一个对象，不通知依赖', () {
    final creator = newDerived();

    final ref = Ref.weakRef();
    var notified = 0;
    ref.addListener(() => notified++);

    final first = creator.hold(ref).value;

    trigger.value = 1;
    expect(notified, 0);

    // A read still hands out the object that was on the slot the whole time.
    expect(identical(creator.hold(Ref.weakRef()).value, first), isTrue);

    // The rebuilt object differs for real: the new one has to be announced.
    cached = Object();
    trigger.value = 2;
    expect(notified, 1);
    expect(identical(creator.hold(Ref.weakRef()).value, cached), isTrue);
  });

  test('重建后对象相等（==）时，也不通知依赖', () {
    equalByValue = true;
    final creator = newDerived();

    final ref = Ref.weakRef();
    var notified = 0;
    ref.addListener(() => notified++);

    creator.hold(ref).value;
    trigger.value = 1;
    expect(notified, 0);

    // Equal by value but a different object: still no notify.
    value = 0;
    trigger.value = 2;
    expect(notified, 0);

    // A different value must reach the dependents.
    value = 1;
    trigger.value = 3;
    expect(notified, 1);
  });

  test('ProviderBase 只原地 onReCreate，实例不替换，且始终通知依赖', () {
    final creator = InstanceCreator<Tracked, void>((ref) => Tracked());
    Tracked.recreated = 0;
    trackedDisposed = 0;
    final ref = Ref.weakRef();
    var notified = 0;
    ref.addListener(() => notified++);

    final first = creator.hold(ref).value;

    trigger.value = 1;
    expect(Tracked.recreated, 1);
    expect(trackedDisposed, 0);
    expect(notified, 1);
    expect(identical(creator.hold(ref).value, first), isTrue);
  });

  test('没有读者时依赖变更立刻释放，下次读重建', () {
    final creator = InstanceCreator<Tracked, void>((ref) => Tracked());
    trackedDisposed = 0;
    final first = creator.read();
    expect(first.mounted, isTrue);

    // The dependency changed and nobody is registered: the object is dropped
    // now, not after the dispose grace window.
    trigger.value = 1;
    expect(trackedDisposed, 1);
    expect(first.mounted, isFalse);

    final second = creator.read();
    expect(identical(first, second), isFalse);
  });

  test('provider 之间通过工厂 ref 建立依赖', () {
    final leafTrigger = ValueNotifierRef(0);
    final leaf = InstanceCreator<int, void>((ref) => leafTrigger.value);
    final derived = InstanceCreator<int, void>(
      (ref) => leaf.hold(ref).value * 10,
    );

    final ref = Ref.weakRef();
    expect(derived.hold(ref).value, 0);

    leafTrigger.value = 2;
    expect(derived.hold(Ref.weakRef()).value, 20);
  });

  test('弱引用读者也会收到重建通知', () {
    final creator = newDerived();

    final ref = Ref.weakRef();
    var notified = 0;
    ref.addListener(() => notified++);
    creator.hold(ref).value;

    // Same object: the comparison swallows the rebuild, weak readers stay quiet.
    trigger.value = 1;
    expect(notified, 0);

    // A real change reaches the weak reader as well.
    cached = Object();
    trigger.value = 2;
    expect(notified, 1);
  });
}
