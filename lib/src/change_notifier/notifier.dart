part of 'notifier_scope.dart';

mixin CloseableMixin {
  void dispose() {
    if (_closed) return;
    _closed = true;
  }

  var _closed = false;

  bool get isClosed => _closed;
}

mixin NotifierRefMixin on RefNodeMixin<Ref>, CloseableMixin {
  @override
  Ref createChildRef() => Ref(onChanged: handleInvalidated);

  /// Publishes the current value again, without touching the value itself.
  @override
  void refresh() => invalidateDependents();

  @override
  void onDependentsChanged() {}

  @override
  void onTempRead() {}

  /// A one-shot read tells a node nothing, so there is no object to drop.
  @override
  void onNoDependents() {}

  @override
  void dispose() {
    if (isClosed) return;
    super.dispose();
    closeNode();
  }
}

mixin NotifierScopeRefMixin<T> on RefListenableMixin, NotifierRefMixin {
  Duration get retryDuration;

  var _isDirty = true;
  var _hasValue = false;
  var _forceNotify = false;
  var _failed = false;

  /// An upstream this node read has changed: mark dirty and queue a recompute.
  ///
  /// This is only the inbound half. Publishing to the node's own readers goes
  /// through [RefListenableMixin.invalidateDependents] like any other node.
  ///
  /// A node that is already dirty swallows the change: either a recompute is
  /// queued already, or the node is in its error state — a failure leaves
  /// `_isDirty` true, so an upstream change does not arm a retry here and the
  /// node stays on its [retryDuration] cadence (or recomputes on the next read).
  @override
  void handleInvalidated() {
    if (_closed) return;
    if (_isDirty) return;
    _isDirty = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _isError = false;

    // The edge list is not consulted here: a node that reads nothing still has
    // to recompute when it is invalidated, and a builder that reads conditionally
    // re-record its edges when it runs again.
    _schedule();
  }

  /// Recomputes even when the node is already dirty or sitting in its error
  /// state: [handleInvalidated] swallows both on purpose, so the forced path
  /// clears the flag and then takes the same route.
  @override
  void refresh() {
    if (_closed) return;
    _forceNotify = true;
    _isDirty = false;
    handleInvalidated();
  }

  var _isError = false;

  void _setError() {
    _isError = true;
    _failed = true;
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

  /// Stores a freshly computed [value] and returns whether readers should be
  /// notified. First values, recovery from an error, forced [refresh]es and
  /// changed values publish; a recompute with an equal value stays quiet.
  bool _publish(T value) {
    final shouldNotify =
        !_hasValue || _failed || _forceNotify || _value != value;
    _value = value;
    _hasValue = true;
    _forceNotify = false;
    _failed = false;
    _error = null;
    _isDirty = false;
    return shouldNotify;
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
      final valueOrAsync = run();
      assert(valueOrAsync is Future<T> || valueOrAsync is T, T);

      T? value;
      if (valueOrAsync case Future<T> v) {
        value = await v;
      } else if (valueOrAsync case T v) {
        value = v;
      }

      if (gen == _generation) {
        final next = value as T;
        final shouldNotify = _publish(next);
        _completeValue(next);
        if (shouldNotify) invalidateDependents();
      } else {
        _completeValue(_value ?? value as T);
        invalidateDependents();
      }
    } catch (e, s) {
      if (gen == _generation) {
        _forceNotify = false;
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
      final value = run() as T;
      if (gen == _generation) {
        final shouldNotify = _publish(value);
        _completeValue(value);
        if (shouldNotify) invalidateDependents();
      } else {
        invalidateDependents();
      }
      return value;
    } catch (e, s) {
      if (gen == _generation) {
        _forceNotify = false;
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

  T? _readWatchValue() => _peek;

  /// Reads the value and records an edge to [context].
  ///
  /// Reading never goes through [value], so the auto-hold path stays out of it
  /// and a node watched from inside its own recompute does not subscribe the
  /// scope twice.
  T? watch(BuildContext context) {
    _watchContext(context);
    return _readWatchValue();
  }

  /// Reads the value and records an edge to [ref].
  T? watchRef(Ref ref) {
    _watchRef(ref);
    return _readWatchValue();
  }

  /// Reads the value and records an edge to [notifier].
  T? watchNotifier(ChangeNotifier notifier) {
    _watchNotifier(notifier);
    return _readWatchValue();
  }

  T? _value;

  dynamic run();
}

class NotifierRefAsync<T>
    with
        RefListenableMixin,
        RefNodeMixin<Ref>,
        CloseableMixin,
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

    final Future<T> call = run();
    return _pending = call
      ..then<void>(
        (v) {
          if (gen == _generation) {
            _pending = null;
            final shouldNotify = _publish(v);
            if (shouldNotify) invalidateDependents();
            _completeValue(v);
          }
        },
        onError: (Object e, StackTrace s) {
          // `catchError` would need to return a `T`, which a failure cannot do;
          // `then(onError:)` is the only shape that handles an error without
          // inventing a value.
          if (gen == _generation) {
            _pending = null;
            _forceNotify = false;
            _setError();
            _isDirty = true;
          }
        },
      );
  }

  @override
  Future<T> run() {
    return builder(childRef);
  }
}

class NotifierRef<T>
    with
        RefListenableMixin,
        RefNodeMixin<Ref>,
        CloseableMixin,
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

  /// `value` is typed `T`, so this read is too: a ref that asks a synchronous
  /// node for its value gets it computed, never a `null` cast.
  @override
  T _readWatchValue() => _readNow();

  @override
  T watch(BuildContext context) {
    _watchContext(context);
    return _readWatchValue();
  }

  @override
  T watchRef(Ref ref) {
    _watchRef(ref);
    return _readWatchValue();
  }

  @override
  T watchNotifier(ChangeNotifier notifier) {
    _watchNotifier(notifier);
    return _readWatchValue();
  }

  @override
  T run() {
    return builder(childRef);
  }
}
