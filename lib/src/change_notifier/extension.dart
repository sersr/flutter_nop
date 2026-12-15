import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../change_notifier.dart';

/// Wraps a [ValueNotifier] in the node every reader shares.
///
/// `.al` returns the same node for the same notifier, so wrapping it again
/// costs nothing and adds no listener.
extension NsValueNotifierExt<T> on ValueNotifier<T> {
  ValueNotifierRefDelegate<T> get al {
    return ValueListenableRef.of(this);
  }
}

/// `.val` on any [ValueListenable]: the node listens to the source.
extension NsValueListenableExt<T extends Object?> on ValueListenable<T> {
  ValueListenableRef<T> get val {
    return .new(this);
  }
}

/// Turns any value into a node: `0.val`, `''.val`, `list.val`.
///
/// [valN] and [valInitNull] both produce an `AV<T?>`; the former keeps `this` as
/// the initial value, the latter starts at `null`.
extension NsValueExt<T extends Object?> on T {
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

/// `.aList` on a notifier that already holds a list.
extension NsValueNotifierListExt<E> on ValueNotifier<List<E>> {
  AList<E> get aList {
    return .notifier(this);
  }
}

/// `.aList` on a notifier that already holds a list.
extension ListExt<E> on List<E> {
  AList<E> get aList {
    return .val(this);
  }
}

/// `.aList` on a node that holds a list.
extension NsListExt<E> on ValueListenableRefMixin<List<E>> {
  AList<E> get aList {
    return .new(this);
  }
}

/// `.aMap` on a notifier that holds a map.
extension MapExt<K, V> on Map<K, V> {
  AMap<K, V> get aMap {
    return .val(this);
  }
}

/// `.aMap` on a notifier that already holds a map.
extension NsValueNotifierMapExt<K, V> on ValueNotifier<Map<K, V>> {
  AMap<K, V> get aMap {
    return .notifier(this);
  }
}

/// `.aMap` on a node that holds a map.
extension NsMapExt<K, V> on ValueListenableRefMixin<Map<K, V>> {
  AMap<K, V> get aMap {
    return .new(this);
  }
}

/// `.ns` on a builder that also receives the [ProviderRef].
extension NsBuilderExt on ProviderCallback {
  Ns get ns {
    return .new(this);
  }
}

/// `.ns` on a plain builder.
extension NsContextExt on WidgetBuilder {
  Ns get ns {
    return .context(this);
  }
}

/// `.ns` on a builder that takes nothing.
///
/// `.value` inside it still subscribes the element: the scope is the element,
/// not the builder's signature.
extension NsPlainExt on Widget Function() {
  Ns get ns {
    return .plain(this);
  }
}

/// `.val` on a function of [Ref]: a node that recomputes what it reads.
extension NsDerivedExt<T> on T Function(Ref ref) {
  NotifierRef<T> get val {
    return .new(this);
  }
}

/// `.val` on an async function of [Ref].
extension NsDerivedAsyncExt<T> on Future<T> Function(Ref ref) {
  NotifierRefAsync<T> get val {
    return .new(this);
  }
}

// extension WatchExt on BuildContext {
//   T watch<T>(ValueListenableRef<T> ref) {
//     return ref.hold(ProviderContainerMixin.of(this).attach(this, T));
//   }
// }
