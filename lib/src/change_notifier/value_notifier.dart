part of 'notifier_scope.dart';

class ValueListenableRef<T>
    with
        RefListenableMixin,
        RefNodeMixin<ProviderRef>,
        NotifierRefMixin,
        ValueListenableRefMixin<T> {
  new _(this._parent) {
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
      _parent.addListener(notifyListeners);
    } catch (e) {
      if (noplogEnabled) {
        nopLog.w(e);
      }
    }
  }

  final ValueListenable<T> _parent;
  void refresh() {
    notifyListeners();
  }

  @override
  T get value {
    _autoHold();
    return _parent.value;
  }

  @override
  set value(T v) {
    if (_parent case ValueNotifier<T> n) {
      n.value = v;
    }
  }

  @override
  T watch(BuildContext context) {
    childRef.attach(context, this);
    return _parent.value;
  }

  @override
  T hold(Ref ref) {
    mount(ref);
    return _parent.value;
  }

  @override
  void dispose() {
    _parent.removeListener(notifyListeners);
    super.dispose();
  }
}

class ValueNotifierRefDelegate<T> extends ValueListenableRef<T> {
  new(ValueNotifier<T> super.parent) : super._();

  ValueNotifier<T> get parent => _parent as ValueNotifier<T>;

  @override
  set value(T v) {
    parent.value = v;
  }
}

mixin ValueListenableRefMixin<T> on RefListenableMixin, NotifierRefMixin {
  T get value;
  set value(T v) {}

  /// Reads the value and records an edge to [ref], ignoring the scope that is
  /// reading right now.
  T hold(Ref ref);

  /// Publish a new value: watched elements first, then the dependents.
  void notify() => notifyListeners();

  T watch(BuildContext context);
}

class ValueNotifierRef<T extends Object?>
    with
        RefListenableMixin,
        RefNodeMixin<ProviderRef>,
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
  set value(T v) {
    if (_value == v) return;

    _value = v;
    notifyListeners();
  }

  void refresh() {
    notifyListeners();
  }

  @override
  T watch(BuildContext context) {
    childRef.attach(context, this);
    return _value;
  }

  @override
  T hold(Ref ref) {
    mount(ref);
    return _value;
  }
}

/// Keeps one weak [Ref] alive per notifier.
///
/// `ref()` reads through a fresh [WeakRef] and hands it here: the stored ref is
/// what keeps the provider instance alive for exactly as long as this notifier
/// lives, so only the first one is kept. Later ones are disposed instead of
/// replacing it — [Ref.dispose] detaches the edge they just registered, which
/// keeps the provider at one entry however often the value is read.
mixin StrongNotifierMixin {
  Ref? _ref;

  bool get attached => _ref != null;
  bool get isClosed;
  bool addStrong(Ref ref) {
    if (isClosed) {
      ref.dispose();
      return false;
    }
    if (_ref != null) {
      ref.dispose();
      return false;
    }

    _ref = ref;
    return true;
  }

  void close() {
    _ref?.dispose();
    _ref = null;
  }
}

class StrongValueNotifier<T extends Object?> extends ValueNotifier<T>
    with StrongNotifierMixin {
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

extension StrongValueNotifierExt<T extends StrongNotifierMixin, P>
    on InstanceCreator<T> {
  T ref({String? group, Object? key}) {
    final instance = _caches[cacheKey(group, null, key)];
    if (instance != null && instance.isClosed) {
      if (instance.value case T v) {
        if (!v.attached) {
          v.addStrong(.weakRef());
        }
        return v;
      }
    }

    final WeakRef ref = .new();
    final v = _slotFor(group, null, key).get(ref);
    if (!v.attached) v.addStrong(ref);
    return v;
  }
}

extension StrongValueNotifierParamsExt<
  T extends StrongNotifierMixin,
  P extends Object
>
    on InstanceCreatorParams<T, P> {
  T ref(P params, {String? group, Object? key, Object? info}) {
    final instance = _caches[cacheKey(group, params, key)];
    if (instance != null && instance.isClosed) {
      if (instance.value case T v) {
        if (!v.attached) {
          v.addStrong(.weakRef());
        }
        return v;
      }
    }

    final WeakRef ref = .new();
    ref.debugInfo = info;
    final v = _slotFor(group, params, key).get(ref);
    if (!v.attached) v.addStrong(ref);

    return v;
  }
}
