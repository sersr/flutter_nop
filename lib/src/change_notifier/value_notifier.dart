part of 'notifier_scope.dart';

class ValueListenableRef<T>
    with
        RefListenableMixin,
        CloseableMixin,
        ChangeNotifierRefBase<T>,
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
      parent.addListener(notify);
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
    if (_closed) return;
    parent.removeListener(notify);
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

mixin ValueListenableRefMixin<T>
    on RefListenableMixin, ChangeNotifierRefBase<T> {
  T get value {
    _autoHold();
    return readValue();
  }

  set value(T v) {}

  /// Publishes the current value to every dependent.
  void notify() => invalidateDependents();
}

class ValueNotifierRef<T extends Object?>
    with
        RefListenableMixin,
        CloseableMixin,
        ChangeNotifierRefBase<T>,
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
    notify();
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

mixin ChangeNotifierRefBase<T> on RefListenableMixin, CloseableMixin {
  /// The value, read without subscribing anything.
  ///
  /// `value` is not usable for this: its getter runs [_autoHold], so calling it
  /// inside a scope would register that scope as a reader too. [watch] must
  /// record exactly the ref it was given and nothing else.
  T readValue();

  /// Pushes the node's output out again, with nothing upstream having changed.
  void refresh() => invalidateDependents();

  /// Reads the value and records an edge to [context], ignoring the scope that
  /// is reading right now.
  T watch(BuildContext context) {
    _watchContext(context);
    return readValue();
  }

  /// Reads the value and records an edge to [ref].
  T watchRef(Ref ref) {
    _watchRef(ref);
    return readValue();
  }

  /// Reads the value and records an edge to [notifier].
  T watchNotifier(ChangeNotifier notifier) {
    _watchNotifier(notifier);
    return readValue();
  }

  /// Reads the value and records an edge to [rebuildable].
  T watchRebuildable(Rebuildable rebuildable) {
    _watchRebuildable(rebuildable);
    return readValue();
  }

  @override
  void onDependentsChanged() {}

  @override
  void onNoDependents() {}

  @override
  void onTempRead() {}
}

class ChangeNotifierRef<P extends Listenable>
    with RefListenableMixin, CloseableMixin, ChangeNotifierRefBase<P> {
  new(this.parent) {
    _listen();
  }

  final P parent;

  @override
  P readValue() => parent;

  void _listen() {
    try {
      parent.addListener(invalidateDependents);
    } catch (e) {
      if (noplogEnabled) {
        nopLog.w(e);
      }
    }
  }

  @override
  void dispose() {
    if (_closed) return;
    super.dispose();
    parent.removeListener(invalidateDependents);
  }
}
