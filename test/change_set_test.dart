import 'package:flutter/foundation.dart';
import 'package:flutter_nop/change_notifier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('delegates set reads to the wrapped notifier value', () {
    final set = NotifierSet<int>(ValueNotifierRef({1, 2, 3}));

    expect(set.length, 3);
    expect(set.first, 1);
    expect(set.last, 3);
    expect(set.contains(2), isTrue);
    expect(set.lookup(2), 2);
    expect(set.where((element) => element.isOdd).toList(), [1, 3]);
    expect(set.union({3, 4}), {1, 2, 3, 4});
    expect(set.intersection({2, 3, 4}), {2, 3});
    expect(set.difference({1, 3}), {2});
  });

  test('set mutations update the value and notify listeners once', () {
    final notifier = ValueNotifierRef(<int>{1, 2, 3});
    final set = NotifierSet<int>(notifier);
    var notifications = 0;
    final Ref ref = Ref(onChanged: () => notifications++);
    set.watchRef(ref);

    expect(set.add(4), isTrue);
    set.addAll([5, 6]);
    expect(set.remove(2), isTrue);
    set.removeWhere((element) => element == 3);
    set.retainWhere((element) => element > 4);
    set.retainAll({5, 6, 7});
    set.removeAll([6, 9]);
    set.clear();

    expect(set.toSet(), isEmpty);
    expect(notifications, 7);

    set.value = {10};
    expect(notifier.value, {10});
    expect(notifications, 8);

    set.notify();
    expect(notifications, 9);
  });

  test('does not notify when a set mutation changes nothing', () {
    final notifier = ValueNotifierRef(<int>{1, 2});
    final set = ASet(notifier);
    var notifications = 0;
    final Ref ref = Ref(onChanged: () => notifications++);
    set.watchRef(ref);

    expect(set.add(1), isFalse);
    set.addAll([1, 2]);
    expect(set.remove(3), isFalse);
    set.removeAll([4, 5]);
    set.removeWhere((element) => element > 10);
    set.retainAll({1, 2, 3});
    set.retainWhere((element) => element > 0);

    expect(notifications, 0);

    set.clear();
    set.clear();
    expect(notifications, 1);
  });

  test('aSet extensions wrap sets, notifiers and existing nodes', () {
    final values = <int>{1}.aSet;
    final notifier = ValueNotifier<Set<int>>({2});
    final wrapped = notifier.aSet;
    final node = ValueNotifierRef(<int>{3});
    final direct = node.aSet;
    var valuesChanged = 0;
    var wrappedChanged = 0;
    var directChanged = 0;
    final valuesRef = Ref(onChanged: () => valuesChanged++);
    final wrappedRef = Ref(onChanged: () => wrappedChanged++);
    final directRef = Ref(onChanged: () => directChanged++);
    values.watchRef(valuesRef);
    wrapped.watchRef(wrappedRef);
    direct.watchRef(directRef);

    values.add(2);
    wrapped.add(3);
    direct.add(4);

    expect(values.toSet(), {1, 2});
    expect(notifier.value, {2, 3});
    expect(node.value, {3, 4});
    expect(valuesChanged, 1);
    expect(wrappedChanged, 1);
    expect(directChanged, 1);
  });
}
