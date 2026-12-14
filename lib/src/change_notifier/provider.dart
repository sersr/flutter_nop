part of 'notifier_scope.dart';

/// Dependency bookkeeping shared by one provider instance.
///
/// There is only one kind of dependent: a weak reader, kept as a
/// [WeakReference] so it never pins the provider. [markNeedsRecreate] walks
/// them so they rebuild in turn; a change of the set itself is reported
/// through `onDependentsChanged`.
///
/// `T get value` and `T get(Ref ref)` are the read API.
mixin ProviderMixin<T> on RefListenableMixin {
  T get value;
  T get(Ref ref);

  /// Forced rebuild, reached from `creator.refresh()` / `ProviderHandle.refresh`.
  ///
  /// A `Ref` has no `refresh` of its own any more: what it can do is
  /// [Ref.invalidate] itself, and pushing a rebuild down to the providers it
  /// read is not part of that.
  void refresh() {}
}

/// What `get()` / `hold()` hand back: the provider, plus the [ref] the read
/// came through.
///
/// [value] reads again through that ref, so a read here records the dependency;
/// [dispose] closes the ref. It does not own the provider — the dependents and
/// the holder slot do.
// final class ProviderHandle<T> {
//   new(this.provider, [Ref? ref]) : ref = ref ?? .weakRef();

//   final ProviderMixin<T> Function() provider;
//   final Ref ref;

//   T get value => provider().get(ref);

//   T watch(BuildContext context) {
//     assert(context.mounted && context is Element, Log.w(context));
//     final attached = ref.attach(context, T);
//     return provider().get(attached);
//   }

//   void refresh() {
//     provider().refresh();
//   }

//   void addListener(VoidCallback listener) {
//     ref.addListener(listener);
//   }

//   void removeListener(VoidCallback listener) {
//     ref.removeListener(listener);
//   }

//   void dispose() {
//     ref.dispose();
//   }
// }

typedef ProviderMixinCallback<T> = ProviderMixin<T> Function();

/// Whether `T` is a live node, i.e. a [RefListenableMixin] subtype.
///
/// A type variable cannot be tested directly, so the covariance of `List` is
/// used to ask the same question about the reified type: a `List<T>` may be
/// handed to a `List<RefListenableMixin>` exactly when `T` is one.
bool _isNodeProduct<T>() => <T>[] is List<RefListenableMixin>;

/// What the creator cache keeps for one key.
///
/// Two kinds share this surface: a [_ProviderInstance], whose product is a
/// value the slot rebuilds and hands to the weak path, and a [_NodeInstance],
/// whose product is a live node the slot only caches.
abstract class _Slot<T, P>
    with
        RefListenableMixin,
        RefNodeMixin<ProviderRefParams<P>>,
        ProviderMixin<T> {
  /// The creator's group, params and key, so the cache can remove a slot.
  Object? get group;
  P get params;
  Object? get key;

  /// A product is on the slot already.
  bool get isReady;

  /// The slot is closed; the creator builds a new one instead of reviving it.
  @override
  bool get isClosed;

  /// The error the last build failed with, if it did.
  Object? get error;

  /// Runs the factory once. A value slot means "once per build", a node slot
  /// means "exactly once".
  void build();
}

/// Slot for a product that is itself a live node, i.e. a [RefListenableMixin].
///
/// A node owns its change graph: it recomputes itself and notifies the refs and
/// elements watching it. So this slot never rebuilds the product — that would
/// only replace its identity — and never demotes it to a weak reference. It
/// keeps the same holding rule as a value slot otherwise: the node is pinned
/// strongly while a ref is attached here, and dropped one grace window after the
/// last one goes.
final class _NodeInstance<T, P> extends _Slot<T, P> {
  _NodeInstance(this._creator, this.group, this.params, this.key);

  final CreatorMixin<T, P> _creator;

  @override
  final Object? group;

  @override
  final P params;

  @override
  final Object? key;

  /// The same window a value slot gets before giving its object up.
  static const _grace = Duration(seconds: 5);

  T? _node;
  Object? _error;
  Timer? _closeTimer;
  var _closed = false;

  @override
  bool get isReady => _node != null;

  @override
  bool get isClosed => _closed;

  @override
  Object? get error => _error;

  @override
  T get value {
    _autoHold();
    if (_node case final node?) return node;
    return build();
  }

  /// Reads register like any provider: a ref on this slot is what keeps the
  /// node strongly held. When the last one goes the node is released, and a
  /// later read builds a fresh one from the same factory.
  @override
  T get(Ref ref) {
    if (_closed) {
      // The node was released; hand the read to the creator so it builds a new
      // one under the same key instead of reviving this slot.
      return _creator._slotFor(group, params, key).get(ref);
    }
    mount(ref);
    return value;
  }

  /// The factory receives typed params, like a value provider does.
  @override
  ProviderRefParams<P> createChildRef() {
    // Nothing can invalidate this slot, so a node held through the factory ref
    // (`..hold(ref)`) stays inert instead of recreating the node on a change.
    return ._inner(onChanged: _neverDirty, params: params);
  }

  void _neverDirty() {}

  /// The difference from a value slot: a change never rebuilds the product. The
  /// node recomputes itself and tells its own readers.
  @override
  void markNeedsRecreate() {}

  @override
  void onDependentsChanged() {
    if (_closed) return;
    if (hasDependents) {
      _cancelClose();
    } else {
      // A slot that was just built has no dependents yet; the read that built
      // it registers one right after, which cancels this countdown.
      _armClose();
    }
  }

  /// A one-shot read pins nothing, it only buys another grace window.
  @override
  void onTempRead() {
    if (_closed || _node == null || !hasNoDependents) return;
    _armClose();
  }

  void _armClose() {
    _closeTimer?.cancel();
    _closeTimer = Timer(_grace, _release);
  }

  void _cancelClose() {
    _closeTimer?.cancel();
    _closeTimer = null;
  }

  /// Drops the cache entry. The node is left alone: somebody outside the slot
  /// may still hold it, and closing it here would break that holder silently.
  void _release() {
    if (_closed) return;
    _closed = true;
    _closeTimer = null;
    _node = null;
    _error = null;
    if (noplogEnabled) {
      nopLog.w('$T:$params');
    }
    _creator._onRemove(this);
  }

  @override
  void refresh() {
    if (noplogEnabled) {
      nopLog.w('$T is a node; refresh() is a no-op, refresh the node itself.');
    }
  }

  @override
  T build() {
    if (_node case final node?) return node;
    if (_closed) {
      throw StateError(
        '$this was released; read it through its creator to build a new one.',
      );
    }
    try {
      final node = _runCreatorFactory<T, P>(_creator, this, childRef);
      _node = node;
      _error = null;
      return node;
    } catch (e) {
      _error = e;
      rethrow;
    } finally {
      // The factory edges only fed the initial value; the node records what it
      // depends on through its own ref.
      childRef._detachProviders();
    }
  }

  @override
  String toString() {
    return '$T:$hashCode';
  }

  @override
  void onNoDependents() {}
}

final class _ProviderInstance<T, P> extends _Slot<T, P>
    with _InstanceSlotMixin<T> {
  new _(this._creator, this.group, this.params, this.key);

  final CreatorMixin<T, P> _creator;

  @override
  final Object? group;

  @override
  final P params;

  @override
  final Object? key;

  /// The factory receives typed params, so the node's own ref carries them.
  @override
  ProviderRefParams<P> createChildRef() {
    return ._inner(onChanged: handleInvalidated, params: params);
  }

  Object? _error;
  StackTrace? _errorStackTrace;

  @override
  Duration grace = .new(seconds: 5);

  /// The value, building one when the slot is empty, and subscribing whatever
  /// scope is reading right now the way `hold(ref)` would.
  @override
  T get value {
    _autoHold();
    return instance;
  }

  /// The instance, building one when the slot is empty.
  ///
  /// All reads land here, so this is the only place that may run the factory;
  /// the lifecycle itself goes through [_peek] and never creates.
  T get instance {
    if (_readOrBuild() case final T v) return v;
    throw StateError(
      '$this is closed; read it through its creator to build a new one.',
    );
  }

  @override
  T? get _peek => switch (_hold) {
    _Hold.strong => _strongSlot as T?,
    _Hold.weak => _weakSlot?.target as T?,
    _Hold.none => null,
  };

  /// Read path: builds when the slot is empty. Returns `null` once the slot is
  /// closed.
  T? _readOrBuild() {
    if (_closed) return null;
    if (_peek is! T) _build();
    return _peek;
  }

  @override
  Object? get error => _error;
  StackTrace? get errorStackTrace => _errorStackTrace;
  bool get hasError => _error != null;

  @override
  T get(Ref ref) {
    if (_closed) {
      // Nothing holds this slot any more: hand the read to the creator so it
      // builds a fresh one under the same key instead of reviving this one.
      return _creator._slotFor(group, params, key).get(ref);
    }

    mount(ref);
    _autoHold();
    return instance;
  }

  @override
  bool get isClosed => _closed;

  @override
  bool get isReady => _ready;

  @override
  void build() => _build();

  /// True while the factory runs. A recreate triggered from inside it (a
  /// dependency notifying its readers) must not re-enter the build.
  var _building = false;

  void _build() {
    if (_closed) return;

    final wasReady = _ready;

    // Nothing still attached to an older object may reach the object this call
    // is about to build.
    _cancelTimers();
    _unbindWeak();
    final previous = _peek;
    _weakSlot = null;
    _strongSlot = null;
    _hold = _Hold.none;
    _generation += 1;

    childRef._detachProviders();
    final wasBuilding = _building;
    _building = true;
    try {
      _error = null;
      _errorStackTrace = null;
      final instance = _strongSlot = _runFactory();

      if (identical(previous, instance)) {
        // The factory handed back the object that was already on the slot (a
        // value read from a cache). It is initialised already, so neither
        // dispose nor the init hooks may run on it again.
        _hold = _Hold.strong;
      } else {
        // Whatever was on the slot is being replaced for good; a [ProviderBase]
        // carries hooks and its own ref, so it has to be closed properly.
        if (previous is ProviderBase) _retire(previous);
        _init(instance);
      }
    } catch (e, s) {
      _error = e;
      _errorStackTrace = s;
      if (!wasReady) rethrow;
    } finally {
      _building = wasBuilding;
    }
  }

  T _runFactory() => _runCreatorFactory<T, P>(_creator, this, childRef);

  @override
  void onDependentsChanged() => _syncSlot();

  /// No reader left: drop the cached object now, the next read rebuilds it.
  /// A factory that is still running owns the slot until it returns.
  @override
  void onNoDependents() {
    if (_building) return;
    _dispose();
  }

  /// A forced rebuild: re-run [ProviderBase.onRefresh] on the live object, then
  /// go through the same path an upstream change takes, so the slot rebuilds and
  /// its readers are notified exactly once.
  ///
  /// `handleInvalidated` -> [markNeedsRecreate] -> [_build] already detaches the
  /// factory edges before it runs, so nothing has to be detached here.
  @override
  void refresh() {
    if (_closed) return;
    if (_peek case ProviderBase i) i.onRefresh();
    handleInvalidated();
  }

  /// The single close path: reached from the dispose timer, from [_onWeakCollected]
  /// when the collected object left nothing behind, and never from a read.
  @override
  void _dispose() {
    if (_closed) return;
    _phase = _SlotPhase.closed;
    _cancelTimers();
    _unbindWeak();

    final instance = _peek;
    _strongSlot = null;
    _weakSlot = null;
    _hold = _Hold.none;
    _error = null;
    _errorStackTrace = null;
    _weakRefs.clear();

    if (noplogEnabled) {
      nopLog.w('$T:$params');
    }
    if (instance case ProviderBase i) _retire(i);

    closeNode();
    _creator._onRemove(this);
  }

  /// Rebuilds right away and compares the result with the object that was on
  /// the slot.
  ///
  /// A factory that reads from a cache hands back the very same object, and a
  /// factory that builds a value object may hand back an equal one: in both
  /// cases nothing downstream can observe a change, so the rebuild is swallowed
  /// and no reader is notified.
  @override
  bool recreateUnchanged() {
    // A create triggered by a dependency notifying its readers must not
    // re-enter the build that is running.
    if (_building) return false;

    final previous = _peek;
    if (previous == null) return false;

    _build();
    // The rebuild leaves the object in the strong slot; hand it back to the
    // normal weak path.
    _syncSlot();

    final next = _peek;
    if (next == null) return false;
    return identical(previous, next) || previous == next;
  }

  @override
  String toString() {
    return '$T:$hashCode';
  }
}

/// Which slot holds the instance right now.
enum _Hold {
  /// No object: the next read builds one.
  none,

  /// [_strongSlot] keeps the object alive.
  strong,

  /// [_weakSlot] holds it, and only [_weakFinalizer] notices when it is gone.
  weak,
}

/// Creation phase of the slot.
enum _SlotPhase {
  /// A build is running; dependents reading the slot are rejected through
  /// [ProviderNotReadyError].
  building,
  ready,
  closed,
}

/// The instance holder: which slot holds the object right now, the grace timers
/// that move it between slots, and the hooks forwarded to [ProviderBase].
///
/// It knows nothing about how an object is built ([_ProviderInstance] does the
/// creating) and nothing about the cache; it only answers "is there an object,
/// who holds it, and when does it stop being held".
///
/// The slot is always in exactly one [_Hold] state, and it only changes in
/// [_syncSlot], the instance's own `_build`, [_becomeWeak] when the grace timer
/// fires, or [_dispose]. GC may empty the weak slot ([_onWeakCollected]) but
/// never moves it to another state: whether the provider closes stays
/// timer-driven, hence deterministic and testable.
mixin _InstanceSlotMixin<T> on ProviderMixin<T> {
  _SlotPhase _phase = _SlotPhase.building;
  _Hold _hold = _Hold.none;

  /// Only while [_hold] is [_Hold.strong].
  Object? _strongSlot;

  /// Only while [_hold] is [_Hold.weak].
  WeakReference? _weakSlot;

  /// Bumped by every create, so a finalizer callback can prove which object it
  /// was attached to.
  int _generation = 0;
  Finalizer? _weakFinalizer;
  final _token = Object();

  /// The instance when it is reachable right now. Never creates one, so the
  /// dispose path cannot run a factory for an object nobody asked for.
  T? get _peek;
  void _dispose();

  /// Closes an object that leaves the slot for good: replaced by a rebuild, or
  /// dropped when the slot itself closes.
  ///
  /// It runs the same steps for both paths — detach the back-pointer, close
  /// the [StrongNotifierMixin] ref, run `onDispose`, then drop the read edges
  /// the object kept through [ProviderBase.ref].
  void _retire(ProviderBase instance) {
    instance._slot = null;
    instance._disposeInner();
    instance.ref.dispose();
  }

  Duration get grace;

  Timer? _weakTimer;
  Timer? _closeTimer;
  var _inGrace = false;

  bool get _ready => _phase == _SlotPhase.ready;
  bool get _closed => _phase == _SlotPhase.closed;

  void _init(T instance) {
    assert(!_closed);
    _cancelTimers();
    _phase = _SlotPhase.ready;
    _hold = _Hold.strong;
    if (instance case ProviderBase i) {
      i._slot = this;
      i.onInit();
    }
  }

  /// Brings the slot in line with the dependents. The only place that decides
  /// between strong, weak and empty.
  void _syncSlot() {
    if (_closed) return;

    if (hasNoDependents) {
      _cancelWeak();
      // Nothing depends on an empty slot, so it closes right away; a held
      // object gets the grace window first.
      if (_hold == _Hold.none) {
        _dispose();
      } else {
        _armClose();
      }
      return;
    }

    // Readers left: hold the object strongly for one more grace window, then
    // let it become collectable.
    _cancelClose();
    if (_hold == _Hold.strong) _armWeak();
  }

  /// Hands the object to a weak slot so nothing pins it any more.
  void _becomeWeak() {
    _weakTimer = null;
    _maybeLeaveGrace();
    if (_closed) return;
    if (_strongSlot case final Object v) {
      if (!_weakable(v)) {
        // Strings, numbers, bools and records cannot be held weakly (neither
        // WeakReference nor Finalizer accepts them). They carry no identity
        // worth keeping, so drop the value: the next read rebuilds it.
        _strongSlot = null;
        _hold = _Hold.none;
        return;
      }
      _bindWeak(v);
      _weakSlot = .new(v);
      _strongSlot = null;
      _hold = _Hold.weak;
    }
  }

  static bool _weakable(Object v) =>
      v is! String && v is! num && v is! bool && v is! Record;

  /// One finalizer per attach, closing over the generation it watches, so a
  /// late callback from an older object can prove itself stale and return.
  void _bindWeak(Object v) {
    _unbindWeak();
    final gen = _generation;
    _weakFinalizer = Finalizer((_) => _onWeakCollected(gen))
      ..attach(v, _token, detach: _token);
  }

  void _unbindWeak() {
    _weakFinalizer?.detach(_token);
    _weakFinalizer = null;
  }

  /// The weakly held object was collected: empty the slot, nothing else.
  void _onWeakCollected(int gen) {
    if (gen != _generation || _hold != _Hold.weak || _closed) return;
    _weakSlot = null;
    _hold = _Hold.none;
    _weakFinalizer = null;
    // No strong dependent left, so the state is gone for good: close the slot
    // now instead of waiting for a read that may never come.
    if (hasNoDependents) _dispose();
  }

  /// (Re)starts the demote countdown. Any ref that shows up pushes the deadline
  /// back to a full [grace], so a grace window only ever expires after
  /// the last read.
  void _armWeak() {
    _cancelWeak();
    _weakTimer = Timer(grace, _becomeWeak);
    _enterGrace();
  }

  /// (Re)starts the close countdown, same rule as [_armWeak].
  void _armClose() {
    _cancelClose();
    _closeTimer = Timer(grace, _dispose);
    _enterGrace();
  }

  void _cancelWeak() {
    if (_weakTimer == null) return;
    _weakTimer!.cancel();
    _weakTimer = null;
    _maybeLeaveGrace();
  }

  void _cancelClose() {
    if (_closeTimer == null) return;
    _closeTimer!.cancel();
    _closeTimer = null;
    _maybeLeaveGrace();
  }

  void _cancelTimers() {
    _weakTimer?.cancel();
    _weakTimer = null;
    _closeTimer?.cancel();
    _closeTimer = null;
    _maybeLeaveGrace();
  }

  void _maybeLeaveGrace() {
    if (_weakTimer == null && _closeTimer == null) _leaveGrace();
  }

  void _enterGrace() {
    if (_inGrace) return;
    _inGrace = true;
    if (_peek case ProviderBase i) i.onStartTimer();
  }

  void _leaveGrace() {
    if (!_inGrace) return;
    _inGrace = false;
    if (_peek case ProviderBase i) i.onStopTimer();
  }

  /// A one-shot read is not a dependent, so it cannot promote or pin anything;
  /// what it does is buy the object another full [grace], exactly like
  /// the old `_stopTimer(); _startTimer();` pair did.
  @override
  void onTempRead() {
    if (_closed || _hold == _Hold.none || !hasNoDependents) return;
    _cancelClose();
    _armClose();
  }
}
