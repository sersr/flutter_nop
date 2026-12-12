import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

/// A provider object that depends on [seed], so `ref.refresh()` has an edge to
/// walk and marks this provider for a recreate afterwards.
final class Source extends ProviderBase {
  Source(super.ref) {
    seed.watchRef(ref).value;
  }

  static final provider = InstanceCreator(Source.new);
}

final seed = InstanceCreator<int, void>((ref) => 0);

var trackedDisposed = 0;

/// A [ProviderBase] that depends on [seed], used to pin down the two rules that
/// separate it from value objects: it is never replaced, and with no reader it
/// is dropped on the spot.
final class Tracked extends ProviderBase {
  Tracked(super.ref) {
    seed.watchRef(ref).value;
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
      Source.provider.watchRef(ref).value;
      return equalByValue ? V(value) : cached;
    });
  }

  setUp(() {
    value = 0;
    equalByValue = false;
    cached = Object();
  });

  test('重建后拿到同一个对象，不通知依赖', () {
    final creator = newDerived();
    final source = Source.provider.watchRef(Ref.strongRef()).value;

    final ref = Ref.strongRef();
    var notified = 0;
    ref.addListener(() => notified++);

    final first = creator.watchRef(ref).value;

    source.ref.refresh();
    expect(notified, 0);

    // A read still hands out the object that was on the slot the whole time.
    expect(identical(creator.watchRef(Ref.strongRef()).value, first), isTrue);

    // The dependency changed for real: the new object has to be announced.
    cached = Object();
    source.ref.refresh();
    expect(notified, 1);
    expect(identical(creator.watchRef(Ref.strongRef()).value, cached), isTrue);
  });

  test('重建后对象相等（==）时，也不通知依赖', () {
    equalByValue = true;
    final creator = newDerived();
    final source = Source.provider.watchRef(Ref.strongRef()).value;

    final ref = Ref.strongRef();
    var notified = 0;
    ref.addListener(() => notified++);

    creator.watchRef(ref).value;
    source.ref.refresh();
    expect(notified, 0);

    // Equal by value but a different object: still no rebuild.
    value = 0;
    source.ref.refresh();
    expect(notified, 0);

    // A different value must reach the dependents.
    value = 1;
    source.ref.refresh();
    expect(notified, 1);
  });

  test('ProviderBase 只原地 onReCreate，实例不替换', () {
    final creator = InstanceCreator<Tracked, void>(Tracked.new);
    Tracked.recreated = 0;
    trackedDisposed = 0;
    final ref = Ref.strongRef();
    final first = creator.watchRef(ref).value;

    first.ref.refresh();
    expect(Tracked.recreated, 1);
    expect(trackedDisposed, 0);
    expect(identical(creator.watchRef(ref).value, first), isTrue);
  });

  test('没有读者时依赖变更立刻释放，下次读重建', () {
    final creator = InstanceCreator<Tracked, void>(Tracked.new);
    trackedDisposed = 0;
    final first = creator.read();
    expect(first.mounted, isTrue);

    // The dependency changed and nobody is registered: the object is dropped
    // now, not after the dispose grace window.
    first.ref.refresh();
    expect(trackedDisposed, 1);
    expect(first.mounted, isFalse);

    final second = creator.read();
    expect(identical(first, second), isFalse);
  });

  test('弱引用读者也会收到重建通知', () {
    final creator = newDerived();
    final source = Source.provider.watchRef(Ref.strongRef()).value;

    final ref = Ref.weakRef();
    var notified = 0;
    ref.addListener(() => notified++);
    creator.watchRef(ref).value;

    // Same object: the comparison swallows the rebuild, weak readers stay quiet.
    source.ref.refresh();
    expect(notified, 0);

    // A real change reaches the weak reader as well.
    cached = Object();
    source.ref.refresh();
    expect(notified, 1);
  });

  test('ProviderBase 原地重建，始终通知依赖', () {
    final creator = InstanceCreator<Source, void>((ref) {
      Source.provider.watchRef(ref).value;
      return Source(ref);
    });
    final source = Source.provider.watchRef(Ref.strongRef()).value;

    final ref = Ref.strongRef();
    var notified = 0;
    ref.addListener(() => notified++);
    creator.watchRef(ref).value;

    source.ref.refresh();
    expect(notified, 1);
  });
}
