part of 'notifier_scope.dart';

/// Dependency bookkeeping shared by one provider instance.
///
/// There are two kinds of dependent: a weak reader, kept as a [WeakReference]
/// so it is collectable and never pins the provider, and a [StrongRef], held
/// directly and released only by its own [Ref.dispose]. A provider with a strong
/// ref is never demoted or closed. [markNeedsRecreate] walks both kinds so they
/// rebuild in turn; a change of either set is reported through
/// `onDependentsChanged`.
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

/// Whether `T` is a live node, i.e. a [RefListenableMixin] subtype.
///
/// A type variable cannot be tested directly, so the covariance of `List` is
/// used to ask the same question about the reified type: a `List<T>` may be
/// handed to a `List<RefListenableMixin>` exactly when `T` is one.
bool _isNodeProduct<T>() => <T>[] is List<RefListenableMixin>;

/// What the creator cache keeps for one key.
///
/// Two kinds share this surface, told apart by the product alone: a
/// [_ProviderInstance] for a plain value, a [_NodeInstance] for a live node.
/// What that changes for a caller is spelled out on [InstanceCreator].
abstract class _Slot<T, P>
    with
        RefListenableMixin,
        RefNodeMixin<ProviderRefParams<P>>,
        ProviderMixin<T> {
  /// The creator this slot belongs to.
  CreatorMixin<T, P> get creator;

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
/// elements watching it. So this slot never rebuilds a node that is still on it —
/// that would only replace its identity. Everything else is the same lifecycle a
/// value slot has: held strongly while a strong ref is attached, handed to a weak
/// slot one grace after the last of them, closed once nobody is left.
final class _NodeInstance<T, P> extends _Slot<T, P>
    with _InstanceSlotMixin<T, P> {
  _NodeInstance(this._creator, this.group, this.params, this.key);

  final CreatorMixin<T, P> _creator;

  @override
  CreatorMixin<T, P> get creator => _creator;

  @override
  final Object? group;

  @override
  final P params;

  @override
  final Object? key;

  /// The same window a value slot gets before giving its object up.
  @override
  Duration grace = .new(seconds: 5);

  @override
  ProviderRefParams<P> createChildRef() {
    // Nothing can invalidate this slot, so a node held through the factory ref
    // (`..hold(ref)`) stays inert instead of recreating the node on a change.
    return ._inner(onChanged: _neverDirty, params: params, owner: this);
  }

  void _neverDirty() {}

  /// The difference from a value slot: a change never rebuilds the product. The
  /// node recomputes itself and tells its own readers.
  @override
  void markNeedsRecreate() {}

  @override
  void refresh() {
    if (noplogEnabled) {
      nopLog.w('$T is a node; refresh() is a no-op, refresh the node itself.');
    }
  }

  @override
  void onNoDependents() {}

  @override
  T build() {
    if (_peek case final T node) return node;
    if (_closed) {
      throw StateError(
        '$this was closed; read it through its creator to build a new one.',
      );
    }
    try {
      final node = _runCreatorFactory<T, P>(_creator, this, childRef);
      _adopt(node);
      return node;
    } catch (e, s) {
      _error = e;
      _errorStackTrace = s;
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
}

/// Slot for a product that is a plain value.
///
/// The factory runs on first read and again on every rebuild, and the slot swaps
/// the object: a [ProviderBase] among them is retired (`onDispose`, `close`, its
/// own ref), anything else is only dropped, and every reader is notified so it
/// reads the new one.
final class _ProviderInstance<T, P> extends _Slot<T, P>
    with _InstanceSlotMixin<T, P> {
  new _(this._creator, this.group, this.params, this.key);

  final CreatorMixin<T, P> _creator;

  @override
  CreatorMixin<T, P> get creator => _creator;

  @override
  final Object? group;

  @override
  final P params;

  @override
  final Object? key;

  /// The factory receives typed params, so the node's own ref carries them.
  @override
  ProviderRefParams<P> createChildRef() {
    return ._inner(onChanged: handleInvalidated, params: params, owner: this);
  }

  @override
  Duration grace = .new(seconds: 5);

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
    _settleWeak();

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
mixin _InstanceSlotMixin<T, P> on _Slot<T, P> {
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

  Object? _error;
  StackTrace? _errorStackTrace;

  /// The object when it is reachable right now. Never creates one, so the
  /// dispose path cannot run a factory for an object nobody asked for.
  T? get _peek => switch (_hold) {
    _Hold.strong => _strongSlot as T?,
    _Hold.weak => _weakSlot?.target as T?,
    _Hold.none => null,
  };

  @override
  Object? get error => _error;
  StackTrace? get errorStackTrace => _errorStackTrace;
  bool get hasError => _error != null;

  /// Every add and remove of a dependent lands here, and so does a weak ref
  /// being collected: the holding decision is made in one place.
  @override
  void onDependentsChanged() => _syncSlot();

  @override
  bool get isReady => _ready;

  @override
  bool get isClosed => _closed;

  /// The value, building one when the slot is empty, and subscribing whatever
  /// scope is reading right now the way `watch(ref)` would.
  @override
  T get value {
    _autoHold();
    return instance;
  }

  /// The object, building one when the slot is empty.
  ///
  /// All reads land here, so this is the only place that may run the factory;
  /// the lifecycle itself goes through [_peek] and never creates.
  T get instance {
    if (_readOrBuild() case final T v) return v;
    throw StateError(
      '$this is closed; read it through its creator to build a new one.',
    );
  }

  /// Read path: builds when the slot is empty. Returns `null` once the slot is
  /// closed.
  T? _readOrBuild() {
    if (_closed) return null;
    _settleWeak();
    if (_peek is! T) build();
    return _peek;
  }

  @override
  T get(Ref ref) {
    if (_closed) {
      // Nothing holds this slot any more: hand the read to the creator so it
      // builds a fresh one under the same key instead of reviving this one.
      return creator._slotFor(group, params, key).get(ref);
    }

    _attachRef(ref);
    _autoHold();
    return instance;
  }

  /// Closes an object that leaves the slot for good: replaced by a rebuild, or
  /// dropped when the slot itself closes.
  ///
  /// It runs the same steps for both paths — detach the back-pointer, close
  /// the [StrongNotifierMixin] ref, run `onDispose`, then drop the read edges
  /// the object kept through [ProviderBase.selfRef].
  void _retire(ProviderBase instance) {
    instance._slot = null;
    instance._disposeInner();
    instance.selfRef.dispose();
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
    _adopt(instance);
    if (instance case ProviderBase i) {
      i._slot = this;
      i.onInit();
    }
  }

  /// Puts a freshly built object on the strong slot.
  void _adopt(T instance) {
    _error = null;
    _errorStackTrace = null;
    _phase = _SlotPhase.ready;
    _strongSlot = instance;
    _hold = _Hold.strong;
  }

  /// The single close path: reached from the close timer, from
  /// [_onWeakCollected] when the collected object left nothing behind, and
  /// never from a read.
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
    _strongRefs.clear();
    _weakRefs.clear();

    if (noplogEnabled) {
      nopLog.w('$T:$params');
    }
    if (instance case ProviderBase i) _retire(i);

    closeNode();
    creator._onRemove(this);
  }

  /// Brings the slot in line with the dependents. The only place that decides
  /// between strong, weak and empty.
  ///
  /// A strong ref pins the object: while one is attached the object stays in the
  /// strong slot. Only with weak readers left does the demote countdown run;
  /// with nobody at all the close countdown does.
  void _syncSlot() {
    if (_closed) return;
    _settleWeak();

    if (hasStrongRefs) {
      _cancelWeak();
      if (_hold == _Hold.weak) _promote();
      if (_hold != _Hold.none) _cancelClose();
      return;
    }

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

    // Only weak readers left: hold the object strongly for one more grace
    // window, then let it become collectable.
    _cancelClose();
    if (_hold == _Hold.strong) _armWeak();
  }

  /// Takes the object back out of the weak slot when a strong ref shows up.
  /// Nothing to take means it was collected: the slot goes empty and the next
  /// read rebuilds.
  void _promote() {
    final target = _weakSlot?.target;
    _unbindWeak();
    _weakSlot = null;
    if (target == null) {
      _hold = _Hold.none;
      return;
    }
    _strongSlot = target;
    _hold = _Hold.strong;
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

  /// Clears a weak slot whose object is already gone.
  ///
  /// GC empties [WeakReference.target] at collection time, but the finalizer
  /// callback is only dispatched to the event loop afterwards, so there is a
  /// window where the slot is weak and empty at once. Every entry that touches
  /// the slot closes that window here instead of waiting for the callback.
  ///
  /// Reports whether it changed the slot: once settled the slot is no longer
  /// weak, so a late callback finds nothing left to do.
  bool _settleWeak() {
    if (_hold != _Hold.weak || _weakSlot?.target != null) return false;
    _unbindWeak();
    _weakSlot = null;
    _hold = _Hold.none;
    return true;
  }

  /// The weakly held object was collected: empty the slot, nothing else.
  void _onWeakCollected(int gen) {
    if (gen != _generation || _hold != _Hold.weak || _closed) return;
    _settleWeak();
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
