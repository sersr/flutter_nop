import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../change_notifier.dart';

/// Wraps a [ValueNotifier] so reading `value` registers for auto listening.
///
/// `.al` on an [AList] / [AMap] returns itself (see [AutoWrapListSelfExt] /
/// [AutoWrapMapSelfExt]), so cached wrappers do not get double wrapped.
extension AutoWrapExt<D extends Object?> on ValueNotifier<D> {
  AutoValueNotifier<D> get al {
    return .new(this);
  }
}

extension AutoWrapListenableExt<D extends Object?> on ValueListenable<D> {
  AutoValueListenable<D> get al {
    return .new(this);
  }
}

/// Turns any value into a notifier: `0.val`, `''.val`, `list.val`.
///
/// [valN] and [valInitNull] both produce an `AV<T?>`; the former keeps `this` as
/// the initial value, the latter starts at `null`.
extension AutoListenNotifierExt<T extends Object?> on T {
  AV<T> get val {
    return .val(this);
  }

  /// init value = this
  AV<T?> get valN {
    return .val(this);
  }

  /// init value = null
  AV<T?> get valInitNull {
    return .val(null);
  }
}

extension AutoWrapLExt<D extends Object?> on ValueNotifier<List<D>> {
  AList<D> get aList {
    return .new(this);
  }
}

extension AutoWrapLAExt<D extends Object?> on AV<List<D>> {
  AList<D> get aList {
    return .new(target);
  }
}

extension AutoWrapMExt<K, V> on ValueNotifier<Map<K, V>> {
  AMap<K, V> get aMap {
    return .new(this);
  }
}

extension AutoWrapMAExt<K, V> on AV<Map<K, V>> {
  AMap<K, V> get aMap {
    return .new(target);
  }
}

/// `.al` on an already wrapped [AList] / [AMap] returns itself.
///
/// Their on-types are strictly more specific than [AutoWrapExt], so `.al` on
/// `profiles.val` still yields an [AMap] with `[]=` / `containsKey` instead of
/// an [AutoValueNotifier].
extension AutoWrapListSelfExt<E> on AList<E> {
  AList<E> get al {
    autoListen();
    return this;
  }
}

extension AutoWrapMapSelfExt<K, V> on AMap<K, V> {
  AMap<K, V> get al {
    autoListen();
    return this;
  }
}

/// `List` → [AList]: every mutation notifies, every read auto-listens.
extension AutoListExt<E> on List<E> {
  AList<E> get val {
    return .val(this);
  }
}

/// `Map` → [AMap]: every mutation notifies, every read auto-listens.
extension AutoMapExt<K, V> on Map<K, V> {
  AMap<K, V> get val {
    return .val(this);
  }
}

/// `() => widget` → [NotifyScope]: the builder reruns when anything it read
/// changes. Same as `Cs(builder)`.
extension CsExt on Widget Function() {
  Cs get cs {
    return .new(this);
  }

  // Cs get csh {
  //   return .new(this, useProvider: false);
  // }
}

/// `(context) => widget` → [NotifyScope], with the [BuildContext] passed in.
extension CsContextExt on WidgetBuilder {
  Cs get cs {
    return .context(this);
  }
}

/// `(context, ref) => widget` → [NotifyScope.provider].
///
/// Use it when the builder reads providers: the [ProviderRef] keeps them alive
/// for as long as the element is mounted.
extension CsContextProviderExt
    on Widget Function(BuildContext context, ProviderRef ref) {
  Cs get cs {
    return .provider(this);
  }
}

/// `() => value` → [AlScope], a derived value recomputed from the notifiers it
/// reads.
///
/// A scope is owned by an [AlScopeManager], and the usual owner is the object
/// that declares it: let the class `with AlScopeManager`, then mount on `this`:
///
/// ```dart
/// final class FormController with AlScopeManager {
///   final valid = false.val;
///   final searchText = ''.val;
///
///   late final hint = () {
///     if (valid.value) return '';
///     return searchText.value;
///   }.mount(this);
/// }
/// ```
///
/// [ProviderBase] already mixes in [AlScopeManager], so inside a provider the
/// same line is just `.mount(this)`. Every scope mounted on an object goes away
/// with `disposeScope()`.
extension AlScopeExt<T> on T Function() {
  AlScope<T> get val {
    return .val(this, null);
  }

  AlScope<T> mount(AlScopeManager manager) {
    return .val(this, manager);
  }
}

/// `() async => value` → [AlScopeAsync]; failures retry after [retryDuration].
///
/// Owned the same way as [AlScopeExt]: `with AlScopeManager` on the class, then
/// `.mount(this)`.
extension AlScopeAsyncExt<T> on Future<T> Function() {
  AlScopeAsync<T> get val {
    return .val(this, null);
  }

  AlScopeAsync<T> mount(
    AlScopeManager manager, {
    Duration retryDuration = const Duration(seconds: 30),
  }) {
    return .val(this, manager, retryDuration: retryDuration);
  }
}

/// Auto-listen helpers that keep the receiver's static type.
///
/// `al` intentionally lives in the separate [AutoListenableAlExt] below, whose
/// on-type is [Listenable] instead of a type variable: an `on T` extension is
/// the most specific one for every receiver, so it would shadow [AutoWrapExt]
/// and break `.al` on subclasses of [ValueNotifier] (`TextEditingController`
/// and friends).
extension AutoListenableSelfExt<T extends Listenable> on T {
  T get alisten {
    autoListen();
    return this;
  }
}

/// `.al` for plain [Listenable]s (`Listenable.merge(...)`, [Animation], ...).
///
/// [AutoWrapExt], [AutoWrapListenableExt] and the collection wrappers are more
/// specific, so [ValueNotifier] (and its subclasses) still resolve to their
/// wrapping versions instead of this one.
extension AutoListenableAlExt on Listenable {
  Listenable get al {
    autoListen();
    return this;
  }

  Listenable get alN => alisten;
  Listenable get alInitNull => alisten;

  Listenable get val => alisten;
  Listenable get valN => alisten;
  Listenable get valInitNull => alisten;
}

extension AutoListenNotifierAExt<T extends Object?> on AV<T> {
  AV<T> get al => this;
  AV<T?> get alN => this;
  AV<T?> get alInitNull => this;
  AV<T> get val => this;
  AV<T?> get valN => this;
  AV<T?> get valInitNull => this;
}
