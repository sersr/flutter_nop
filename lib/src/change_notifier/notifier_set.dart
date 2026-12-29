import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

import 'notifier_scope.dart';

typedef ASet<E> = NotifierSet<E>;

extension type NotifierSet<E>(ValueListenableRefMixin<Set<E>> target)
    implements ValueListenableRefMixin<Set<E>> {
  NotifierSet.val(Set<E> set) : this(ValueNotifierRef(set));
  NotifierSet.notifier(ValueNotifier<Set<E>> v)
    : this(ValueListenableRef.of(v));

  Set<E> get _value => target.value;

  Set<E> get value {
    return target.value;
  }

  int get length => value.length;

  E get first => value.first;

  E get last => value.last;

  E get single => value.single;

  Iterator<E> get iterator => value.iterator;

  bool add(E value) {
    final added = _value.add(value);
    if (added) notify();
    return added;
  }

  void addAll(Iterable<E> iterable) {
    final before = _value.length;
    _value.addAll(iterable);
    if (_value.length != before) notify();
  }

  void clear() {
    if (_value.isEmpty) return;
    _value.clear();
    notify();
  }

  bool remove(Object? value) {
    final removed = _value.remove(value);
    if (removed) notify();
    return removed;
  }

  void removeAll(Iterable<Object?> elements) {
    final before = _value.length;
    _value.removeAll(elements);
    if (_value.length != before) notify();
  }

  void removeWhere(bool Function(E element) test) {
    final before = _value.length;
    _value.removeWhere(test);
    if (_value.length != before) notify();
  }

  void retainAll(Iterable<Object?> elements) {
    final before = _value.length;
    _value.retainAll(elements);
    if (_value.length != before) notify();
  }

  void retainWhere(bool Function(E element) test) {
    final before = _value.length;
    _value.retainWhere(test);
    if (_value.length != before) notify();
  }

  bool any(bool Function(E element) test) => value.any(test);

  Set<R> cast<R>() => value.cast<R>();

  bool contains(Object? element) => value.contains(element);

  bool containsAll(Iterable<Object?> other) => value.containsAll(other);

  Set<E> difference(Set<Object?> other) => value.difference(other);

  E elementAt(int index) => value.elementAt(index);

  bool every(bool Function(E element) test) => value.every(test);

  Iterable<T> expand<T>(Iterable<T> Function(E element) toElements) =>
      value.expand(toElements);

  E firstWhere(bool Function(E element) test, {E Function()? orElse}) =>
      value.firstWhere(test, orElse: orElse);

  T fold<T>(T initialValue, T Function(T previousValue, E element) combine) =>
      value.fold(initialValue, combine);

  void forEach(void Function(E element) action) => value.forEach(action);

  Iterable<E> followedBy(Iterable<E> other) => value.followedBy(other);

  Set<E> intersection(Set<Object?> other) => value.intersection(other);

  bool get isEmpty => value.isEmpty;

  bool get isNotEmpty => value.isNotEmpty;

  String join([String separator = '']) => value.join(separator);

  E lastWhere(bool Function(E element) test, {E Function()? orElse}) =>
      value.lastWhere(test, orElse: orElse);

  E? lookup(Object? element) => value.lookup(element);

  Iterable<T> map<T>(T Function(E element) toElement) => value.map(toElement);

  E reduce(E Function(E value, E element) combine) => value.reduce(combine);

  E singleWhere(bool Function(E element) test, {E Function()? orElse}) =>
      value.singleWhere(test, orElse: orElse);

  Iterable<E> skip(int count) => value.skip(count);

  Iterable<E> skipWhile(bool Function(E element) test) => value.skipWhile(test);

  Iterable<E> take(int count) => value.take(count);

  Iterable<E> takeWhile(bool Function(E element) test) => value.takeWhile(test);

  List<E> toList({bool growable = true}) => value.toList(growable: growable);

  Set<E> toSet() => value.toSet();

  Set<E> union(Set<E> other) => value.union(other);

  Iterable<E> where(bool Function(E element) test) => value.where(test);

  Iterable<T> whereType<T>() => value.whereType<T>();
}

extension ASNullableIterableExtensions<T extends Object> on ASet<T?> {
  Iterable<T> get nonNulls => value.nonNulls;
}

extension ASIterableExtensions<T> on ASet<T> {
  Iterable<(int, T)> get indexed => value.indexed;

  T? get firstOrNull {
    final iterator = value.iterator;
    if (iterator.moveNext()) return iterator.current;
    return null;
  }

  T? get lastOrNull => value.lastOrNull;

  T? get singleOrNull {
    final iterator = value.iterator;
    if (iterator.moveNext()) {
      final result = iterator.current;
      if (!iterator.moveNext()) return result;
    }
    return null;
  }

  T? elementAtOrNull(int index) => value.elementAtOrNull(index);
}
