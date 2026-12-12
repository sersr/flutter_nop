import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nop/nop.dart';

import '../../flutter_nop.dart';
import '../router/router.dart';

part 'provider.dart';
part 'ref.dart';
part 'route_node.dart';

// part 'provider_scope.dart';

/// Reactive state + dependency graph for Flutter, built on [ValueNotifier].
///
/// Three pieces work together:
///
/// * nodes — [ValueListenableRef] / [AList] / [AMap] / [NotifierRef] wrap a
///   value and hold the refs that read them. `.value` subscribes whoever is
///   reading right now, and `hold(ref)` / `watch(context)` name the reader when
///   the code runs outside a scope;
/// * scopes — [NotifyScope] (`.ns`) owns an element and a [ProviderRef] that is
///   pushed for the duration of the build, so a plain `.value` inside it
///   subscribes the element. A node recompute and a provider factory push their
///   own ref the same way: one stack of readers, never a zone;
/// * providers — [InstanceCreator] lazily builds and caches an object, records
///   the read edges of its factory, and disposes it once nothing reads it.
///
/// See `doc/change_notifier.md` for the full guide and examples.

typedef Ns = NotifyScope;

typedef AV<T> = ValueNotifierRef<T>;

typedef VNR<T> = ValueListenableRef<T>;

/// What a graph node and a notifier have in common: their own [childRef].
///
/// Every node is both a reader and a listenable. [childRef] is that identity —
/// the ref the node mounts on everything it reads, and the ref that carries the
/// elements watching it. [RefListenerMixin.refIsValid] keeps it out of the
/// node's own dependents, and [markDirty] is the single thing an upstream
/// change does.
///
/// Concrete nodes differ only below this line: a provider puts a slot on it,
/// a notifier puts a value on it.
mixin RefNodeMixin<R extends ProviderRef> on RefListenerMixin {
  /// The ref this node reads through. Typed per node, because a
  /// `_ProviderInstance` hands the factory a `ProviderRefParams`.
  R createChildRef();

  late final R childRef = createChildRef();

  /// A node this one read has changed. The slot layer listens for this to
  /// rebuild itself; a notifier layer overrides it to schedule a recompute.
  void markDirty() => markNeedsRecreate();

  @override
  bool refIsValid(Ref ref) => !identical(ref, childRef);

  @override
  void onDependentsChanged() {}

  @override
  void onTempRead() {}

  /// A one-shot read tells a node nothing, so there is no object to drop.
  @override
  void onNoDependents() {}

  /// Drops what this node read, so the rebuild that follows records the edges
  /// again against the live objects. A node that computes a value overrides it
  /// to recompute as well.
  @override
  void handleRefresh() => childRef._detachProviders();

  /// Closes the node's own ref: its watched elements and its read edges.
  void closeNode() => childRef.dispose();
}

mixin NotifierRefMixin on RefNodeMixin<ProviderRef> {
  @override
  ProviderRef createChildRef() => ProviderRef._inner(onChanged: markDirty);

  /// The value changed: rebuild the elements watching it first, then walk the
  /// dependents.
  ///
  /// Deliberately not routed through [ProviderRef.markDirty]: that one ends in
  /// `onChanged` -> [markDirty], and a notifier that re-enters its own dirty
  /// path on every publish (`NotifierRef` recomputing) would never settle.
  void notifyListeners() {
    childRef.update();
    markNeedsRecreate();
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    closeNode();
  }

  /// A refresh reaches the nodes this one read: drop the read edges and
  /// recompute against them.
  @override
  void handleRefresh() {
    super.handleRefresh();
    markDirty();
  }

  var _closed = false;

  @override
  bool get isClosed => _closed;

  @override
  void onTempRead() {}
}

mixin NotifierScopeRefMixin<T> on RefListenerMixin, NotifierRefMixin {
  Duration get retryDuration;

  var _isDirty = true;

  @override
  void markDirty() {
    if (_closed) return;
    if (_isDirty) return;
    _isDirty = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _isError = false;

    if (!childRef.hasProviders) {
      return;
    }
    _schedule();
  }

  var _isError = false;

  void _setError() {
    _isError = true;
    _retryFuture();
  }

  Completer<T>? _retryCompleter;
  Object? _error;

  /// Held by the retry timer instead of `this`.
  ///
  /// A timer's callback is rooted by the event loop, so closing over the node
  /// would keep a failing [NotifierRefAsync] alive forever: every failure arms
  /// another timer. The timer only carries this weak handle, so a node nobody
  /// references any more is still collectable and the timer becomes a no-op.
  late final _weakSelf = WeakReference<NotifierScopeRefMixin<T>>(this);

  Future<T>? _retryFuture() {
    if (!_isError) return null;
    if (isClosed) return null;

    final timer = _retryTimer;
    if (timer == null || !timer.isActive) {
      _retryTimer?.cancel();
      _retryTimer = _armWeakRetry(retryDuration, _weakSelf);
    }

    if (_retryCompleter case var c?) {
      return c.future;
    }
    final c = _retryCompleter = Completer<T>.sync();
    // The retry future is handed to whoever asks, but a node dropped while
    // retrying has no listener left. `ignore` marks it handled so a failure
    // does not surface as an unhandled async error; real listeners still get it.
    c.future.ignore();
    return c.future;
  }

  void _completeValue(T v) {
    if (_retryCompleter case var c? when !c.isCompleted) {
      c.complete(v);
    }
    _error = null;
    _retryCompleter = null;
  }

  void _completeError(Object e, StackTrace s) {
    if (_retryCompleter case var c? when !c.isCompleted) {
      c.completeError(e, s);
      _error = e;
    }

    _retryCompleter = null;
  }

  Timer? _retryTimer;
  void _schedule() {
    if (!_isDirty) return;
    if (_scheduled) return;
    _scheduled = true;

    if (_isError) {
      _retryFuture();
      return;
    }

    _retryTimer?.cancel();
    scheduleMicrotask(_recompute);
  }

  var _generation = 0;

  Object _nextGeneration() {
    _generation += 1;
    return _generation;
  }

  var _scheduled = false;

  /// Runs the builder with this node's own ref as the current reader, so a
  /// `.value` inside it records the same edge `hold(ref)` would.
  ///
  /// Only the synchronous part of the builder is covered: reads after an
  /// `await` happen outside the scope and do not subscribe.
  dynamic _runScoped() {
    _readers.add(childRef);
    try {
      return run();
    } finally {
      _readers.removeLast();
    }
  }

  void _recompute() async {
    _scheduled = false;
    if (!_isDirty) return;

    if (isClosed) return;
    _compute();
  }

  void _compute() async {
    final gen = _nextGeneration();
    _isError = false;
    _isDirty = false;
    try {
      final valueOrAsync = _runScoped();
      assert(valueOrAsync is Future<T> || valueOrAsync is T, T);

      T? value;
      if (valueOrAsync case Future<T> v) {
        value = await v;
      } else if (valueOrAsync case T v) {
        value = v;
      }

      if (gen == _generation) {
        _value = value;
        _error = null;
        _isDirty = false;
      }
      _completeValue(_value ?? value as T);
      notifyListeners();
    } catch (e, s) {
      if (gen == _generation) {
        _setError();
        _isDirty = true;
      }
      _completeError(e, s);
    }
  }

  /// Computes right now instead of on the next microtask.
  ///
  /// Only a synchronous node uses it: `NotifierRef<T>.value` is typed `T`, so a
  /// first read that returned `null` and left the work to a microtask would
  /// hand a `null` to a non-nullable getter.
  T _computeSync() {
    _scheduled = false;
    final gen = _nextGeneration();
    _isError = false;
    _isDirty = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    try {
      final value = _runScoped() as T;
      if (gen == _generation) {
        _value = value;
        _error = null;
        _completeValue(value);
      }
      notifyListeners();
      return value;
    } catch (e, s) {
      if (gen == _generation) {
        _setError();
        _isDirty = true;
      }
      _completeError(e, s);
      rethrow;
    }
  }

  T? get value {
    _autoHold();
    return _peek;
  }

  T? get _peek {
    if (_value case T v when !_isDirty) {
      return v;
    }

    if (!_scheduled && _isDirty) {
      _schedule();
    }

    return _value;
  }

  T? watch(BuildContext context) {
    assert(context.mounted && context is Element, Log.w(context));
    childRef.attach(context, this);
    return _peek;
  }

  T? hold(Ref ref) {
    mount(ref);
    return _peek;
  }

  T? _value;

  dynamic run();
}

class NotifierRefAsync<T>
    with
        RefListenerMixin,
        RefNodeMixin<ProviderRef>,
        NotifierRefMixin,
        NotifierScopeRefMixin<T> {
  new(this.builder, {this.retryDuration = const .new(seconds: 5)});

  final Future<T> Function(Ref ref) builder;

  @override
  final Duration retryDuration;

  Future<T>? _pending;

  Future<T> get valueAsync {
    _autoHold();
    return _readAsync();
  }

  Future<T> _readAsync() {
    if (_value case T v when !_isDirty) {
      return Future.syncValue(v);
    }

    if (_pending case var v?) {
      return v;
    }

    if (_retryFuture() case var v?) {
      return v;
    }

    _isError = false;
    _isDirty = false;
    final gen = _nextGeneration();

    final call = _runScoped() as Future<T>;
    return _pending = call
      ..then<void>((v) {
        if (gen == _generation) {
          _pending = null;
          _value = v;
          _error = null;
          _isDirty = false;
          _completeValue(v);
        }
      }, onError: (Object e, StackTrace s) {
        // `catchError` would need to return a `T`, which a failure cannot do;
        // `then(onError:)` is the only shape that handles an error without
        // inventing a value.
        if (gen == _generation) {
          _pending = null;
          _setError();
          _isDirty = true;
        }
      });
  }

  @override
  Future<T> run() {
    return builder(childRef);
  }
}

class NotifierRef<T>
    with
        RefListenerMixin,
        RefNodeMixin<ProviderRef>,
        NotifierRefMixin,
        NotifierScopeRefMixin<T> {
  new(this.builder, {this.retryDuration = const .new(seconds: 5)});

  final T Function(Ref ref) builder;
  @override
  final Duration retryDuration;

  @override
  T get value {
    _autoHold();
    return _readNow();
  }

  T _readNow() {
    if (_error case var error?) {
      throw error;
    }
    // A stale read computes now: the `T` below must never be a failed null
    // cast. A microtask that was already scheduled finds `_isDirty` cleared and
    // returns without doing the work twice.
    if (_isDirty) return _computeSync();
    return _peek as T;
  }

  @override
  T watch(BuildContext context) {
    assert(context.mounted && context is Element, Log.w(context));
    childRef.attach(context, this);
    return _readNow();
  }

  @override
  T hold(Ref ref) {
    mount(ref);
    return _readNow();
  }

  @override
  T run() {
    return builder(childRef);
  }
}

class ValueListenableRef<T>
    with
        RefListenerMixin,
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

mixin ValueListenableRefMixin<T> on RefListenerMixin, NotifierRefMixin {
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
        RefListenerMixin,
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

typedef ProviderCallback = Widget Function(
  BuildContext context,
  ProviderRef ref,
);

/// Widget that rebuilds when a node read in its builder changes.
///
/// Usually written with `.ns`:
///
/// ```dart
/// Widget counter() => () => Text('${count.watch(context)}').ns;
/// ```
///
/// The [ProviderCallback] shape gets a [ProviderRef] instead, which is what a
/// provider read in the builder is held through: `creator.hold(ref).value`.
class NotifyScope extends Widget {
  const new(ProviderCallback this.builder, {super.key, this.debugLabel});
  const new context(WidgetBuilder this.builder, {super.key, this.debugLabel});

  /// A builder that takes nothing: the element still pushes its ref, so a
  /// plain `.value` read inside subscribes this element.
  const new plain(Widget Function() this.builder, {
    super.key,
    this.debugLabel,
  });

  final Function builder;
  final String? debugLabel;

  @override
  Element createElement() => NotifyScopeElement(this);
}

class NotifyScopeElement extends ComponentElement with _NotifyScopeElementMixin {
  new(NotifyScope super.widget);

  @override
  NotifyScope get widget => (super.widget as NotifyScope);

  Function get builder => widget.builder;

  String? get debugLabel => widget.debugLabel;
  @override
  Widget build() {
    // The builder reads nodes: while it runs, this element is the reader every
    // `.value` subscribes to. Pushed and popped synchronously, so an exception
    // in the builder cannot leave the scope behind.
    final ref = providerRef;
    _readers.add(ref);
    try {
      switch (builder) {
        case WidgetBuilder builder:
          return builder(this);
        case ProviderCallback builder:
          return builder(this, ref);
        case Widget Function() builder:
          return builder();
      }
      throw StateError(
        'NotifyScope: unsupported builder ${builder.runtimeType}. '
        'Expected Widget Function(), Widget Function(BuildContext) '
        'or Widget Function(BuildContext, ProviderRef).',
      );
    } finally {
      _readers.removeLast();
    }
  }

  @override
  void update(covariant Widget newWidget) {
    super.update(newWidget);
    rebuild(force: true);
  }
}

mixin _NotifyScopeElementMixin on Element {
  late final ProviderRef providerRef = ._inner(onChanged: markDirty);

  /// Rebuilds this element when something it reads changes.
  void markDirty() {
    markNeedsBuild();
  }

  @override
  void mount(Element? parent, Object? newSlot) {
    super.mount(parent, newSlot);
    providerRef.resolveManager(this);
  }

  /// A rebuild re-records every edge it wants, so the previous ones go first.
  /// Without this a builder that stopped reading a provider would keep its ref
  /// registered on it for the whole life of the element.
  @override
  void performRebuild() {
    providerRef.clearListeners();
    super.performRebuild();
  }

  @override
  void unmount() {
    providerRef.dispose();
    super.unmount();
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
