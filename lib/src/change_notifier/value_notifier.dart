part of 'notifier_scope.dart';

class ValueListenableRef<T>
    with
        RefListenableMixin,
        RefNodeMixin<Ref>,
        NotifierRefMixin,
        ValueListenableRefMixin<T> {
  new _(this.parent) {
    _listen();
  }

  /// One node per source notifier.
  ///
  /// `.al` / `.val` are read on every build and every factory run, and a fresh
  /// wrapper each time would add one listener to the source and never remove
  /// it. The node is keyed weakly, so it is dropped together with the notifier
  /// it wraps and never keeps that notifier alive.
  static final _nodes = Expando<Object>();

  /// The single node for [parent], created on first use and kept as long as the
  /// notifier itself.
  static ValueNotifierRefDelegate<T> of<T>(ValueNotifier<T> parent) {
    if (_nodes[parent] case final ValueNotifierRefDelegate<T> node) return node;
    final node = ValueNotifierRefDelegate<T>(parent);
    _nodes[parent] = node;
    return node;
  }

  factory ValueListenableRef(ValueListenable<T> parent) {
    if (_nodes[parent] case final ValueListenableRef<T> node) return node;
    if (parent case ValueNotifier<T> parent) return of(parent);
    final node = ValueListenableRef<T>._(parent);
    _nodes[parent] = node;
    return node;
  }

  void _listen() {
    try {
      parent.addListener(notifyListeners);
    } catch (e) {
      if (noplogEnabled) {
        nopLog.w(e);
      }
    }
  }

  final ValueListenable<T> parent;

  @override
  T get value {
    _autoHold();
    return parent.value;
  }

  @override
  T readValue() => parent.value;

  @override
  set value(T v) {
    if (parent case ValueNotifier<T> n) {
      n.value = v;
    }
  }

  @override
  void dispose() {
    parent.removeListener(notifyListeners);
    super.dispose();
  }
}

class ValueNotifierRefDelegate<T> extends ValueListenableRef<T> {
  new(ValueNotifier<T> super.parent) : super._();

  @override
  ValueNotifier<T> get parent => super.parent as ValueNotifier<T>;

  @override
  set value(T v) {
    parent.value = v;
  }
}

mixin ValueListenableRefMixin<T> on RefListenableMixin, NotifierRefMixin {
  T get value {
    _autoHold();
    return readValue();
  }

  set value(T v) {}

  /// The value, read without subscribing anything.
  ///
  /// `value` is not usable for this: its getter runs [_autoHold], so calling it
  /// inside a scope would register that scope as a reader too. [watch] must
  /// record exactly the ref it was given and nothing else.
  T readValue();

  /// Publish a new value: watched elements first, then the dependents.
  void notify() => notifyListeners();

  /// Reads the value and records an edge to one owner, ignoring the scope that
  /// is reading right now.
  ///
  /// A [BuildContext] mounts the element itself, a [Ref] mounts the owner it
  /// carries, and a [ProviderBase] mounts itself, so a caller that already
  /// owns a reader (`this`, a factory ref) passes it here.
  T watch(Object owner) {
    attachReader(owner);
    return readValue();
  }
}

class ValueNotifierRef<T extends Object?>
    with
        RefListenableMixin,
        RefNodeMixin<Ref>,
        NotifierRefMixin,
        ValueListenableRefMixin<T> {
  new(this._value);

  T _value;
  @override
  T get value {
    _autoHold();
    return _value;
  }

  @override
  T readValue() => _value;

  @override
  set value(T v) {
    if (_value == v) return;

    _value = v;
    notifyListeners();
  }
}

/// Keeps one ref so the provider slot it read stays alive until [close].
///
/// The ref comes from the `InstanceCreator.ref()` extension. Attaching it to
/// the slot registers a reader; the slot holds that reader weakly, so keeping
/// the ref here is what keeps the edge (and the cached instance) alive. [close]
/// disposes the ref, detaches the edge, and lets the slot close.
///
/// Only the first ref is kept. A later `.ref()` sees the kept ref, attaches no
/// second edge, and returns the instance already on the slot.
mixin RefKeeperMixin {
  Ref? _ref;

  /// Whether this object is already closed. A closed one keeps nothing, so a
  /// ref handed to it afterwards is not stored.
  bool get isClosed;

  bool get _hasRef => _ref != null;

  /// Keeps [ref] when nothing is kept yet and the object is open.
  void _keepRef(Ref ref) {
    if (isClosed || _ref != null) {
      ref.dispose();
      return;
    }
    _ref = ref;
  }

  /// Drops the kept ref, which detaches the edge it registered.
  void close() {
    _ref?.dispose();
    _ref = null;
  }
}

/// A [ValueNotifier] that holds on to the provider instance it reads, until it
/// is disposed.
class StrongValueNotifier<T extends Object?> extends ValueNotifier<T>
    with RefKeeperMixin {
  new(super._value);

  var _closed = false;

  @override
  bool get isClosed => _closed;
  @override
  void dispose() {
    close();
    _closed = true;
    super.dispose();
  }
}

/// Arms a retry on a [WeakReference] alone.
///
/// The callback is created by a top-level function so it captures nothing but
/// its parameters: a closure written inline in a method of the node can share
/// that method's (or the async caller's) context and keep the node alive.
Timer _armWeakRetry<T>(
  Duration duration,
  WeakReference<NotifierScopeRefMixin<T>> self,
) {
  return Timer(duration, () {
    if (self.target case final node?) node._recompute();
  });
}

extension StrongValueNotifierExt<T extends RefKeeperMixin, P>
    on InstanceCreator<T> {
  /// Reads the notifier and lets it keep the edge, so the instance stays in the
  /// cache until the notifier closes.
  ///
  /// Once a ref is kept, later calls return the cached notifier without
  /// attaching another edge.
  T ref({String? group, Object? key}) {
    final slot = _slotFor(group, null, key);
    final v = slot.value;
    if (!v.isClosed && !v._hasRef) {
      final ref = Ref();
      v._keepRef(ref);
      slot.get(ref);
    }
    return v;
  }
}

extension StrongValueNotifierParamsExt<
  T extends RefKeeperMixin,
  P extends Object
>
    on InstanceCreatorParams<T, P> {
  /// Reads the notifier for [params] and lets it keep the edge, so the instance
  /// stays in the cache until the notifier closes.
  ///
  /// Once a ref is kept, later calls return the cached notifier without
  /// attaching another edge.
  T ref(P params, {String? group, Object? key, Object? info}) {
    final slot = _slotFor(group, params, key);
    final v = slot.value;
    if (!v.isClosed && !v._hasRef) {
      final ref = Ref();
      v._keepRef(ref);
      slot.get(ref);
    }
    return v;
  }
}
