import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../change_notifier.dart';

/// Wraps a [ValueNotifier] so reading `value` registers for auto listening.
///
/// `.al` on an [AList] / [AMap] returns itself (see [AutoWrapListSelfExt] /
/// [AutoWrapMapSelfExt]), so cached wrappers do not get double wrapped.
extension AutoWrapExt<D extends Object?> on ValueNotifier<D> {
  ValueNotifierRefDelegate<D> get al {
    return .new(this);
  }
}

extension AutoWrapListenableExt<D extends Object?> on ValueListenable<D> {
  ValueListenableRef<D> get val {
    return .new(this);
  }
}

/// Turns any value into a notifier: `0.val`, `''.val`, `list.val`.
///
/// [valN] and [valInitNull] both produce an `AV<T?>`; the former keeps `this` as
/// the initial value, the latter starts at `null`.
extension AutoListenNotifierExt<T extends Object?> on T {
  AV<T> get val {
    return .new(this);
  }

  /// init value = this
  AV<T?> get valN {
    return .new(this);
  }

  /// init value = null
  AV<T?> get valInitNull {
    return .new(null);
  }
}

extension AutoWrapLExt<D extends Object?> on ValueNotifier<List<D>> {
  AList<D> get aList {
    return .notifier(this);
  }
}

extension AutoWrapLAExt<D extends Object?> on AV<List<D>> {
  AList<D> get aList {
    return .new(this);
  }
}

extension AutoWrapMExt<K, V> on ValueNotifier<Map<K, V>> {
  AMap<K, V> get aMap {
    return .notifier(this);
  }
}

extension AutoWrapMAExt<K, V> on AV<Map<K, V>> {
  AMap<K, V> get aMap {
    return .new(this);
  }
}

extension CsContextProviderExt
    on Widget Function(BuildContext context, ProviderRef ref) {
  Ns get ns {
    return .new(this);
  }
}

extension CsContextExt on Widget Function(BuildContext context) {
  Ns get ns {
    return .context(this);
  }
}

extension NotifierRefExt<T> on T Function(Ref ref) {
  NotifierRef<T> get val {
    return .new(this);
  }
}

extension AlScopeAsyncExt<T> on Future<T> Function(Ref ref) {
  NotifierRefAsync<T> get val {
    return .new(this);
  }
}
