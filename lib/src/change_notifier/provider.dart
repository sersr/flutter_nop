part of 'notifier_scope.dart';

/// Dependency bookkeeping shared by one provider instance.
///
/// There is one kind of dependent: an owner — an element, a state, a node, an
/// instance — held weakly and keyed by identity, so a reader never pins the
/// provider and a provider never pins a reader. An owner that is alive keeps the
/// object on the slot; [markNeedsRecreate] walks them so they rebuild in turn;
/// a change of the set is reported through `onDependentsChanged`.
///
/// `T get value` and the typed read methods are the read API.
mixin ProviderMixin<T> on RefListenableMixin {
  T get value;

  /// Forced rebuild, reached from `creator.refresh()`.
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
        RefNodeMixin<RefParams<P>>,
        ProviderMixin<T>,
        ContainerManagedMixin {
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

  /// A one-shot read: builds when the slot is empty, restarts the close
  /// countdown, and registers nothing.
  T readTemp();

  T _readContext(BuildContext context);
  T _readRef(Ref ref);
  T _readProvider(ProviderBase owner);
  T _readNotifier(ChangeNotifier notifier);
  T _readNode(RefNodeMixin<Ref> node);
}

/// Slot for a product that is itself a live node, i.e. a [RefListenableMixin].
///
/// A node owns its change graph: it recomputes itself and notifies the refs and
/// elements watching it. So this slot never rebuilds a node that is still on it —
/// that would only replace its identity. Everything else is the same lifecycle a
/// value slot has: held while an owner is attached, closed one grace after the
/// last of them is gone.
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
  RefParams<P> createChildRef() {
    // Nothing can invalidate this slot, so a node held through the factory ref
    // (`..hold(ref)`) stays inert instead of recreating the node on a change.
    return RefParams(onChanged: _neverDirty, params: params);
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
  RefParams<P> createChildRef() {
    return RefParams(onChanged: _scheduleRecreate, params: params);
  }

  var _recreateScheduled = false;

  /// Upstream dependency changed. Changes in the same turn coalesce into one
  /// rebuild on the next microtask; with no reader left, drop right away.
  void _scheduleRecreate() {
    if (_closed) return;
    if (hasNoDependents) {
      handleInvalidated();
      return;
    }
    if (_recreateScheduled) return;
    _recreateScheduled = true;
    scheduleMicrotask(() {
      _recreateScheduled = false;
      if (_closed) return;
      handleInvalidated();
    });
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
    final previous = _peek;
    _object = null;
    childRef._detachProviders();
    final wasBuilding = _building;
    _building = true;
    try {
      _error = null;
      _errorStackTrace = null;
      final instance = _object = _runFactory();

      if (identical(previous, instance)) {
        // The factory handed back the object that was already on the slot (a
        // value read from a cache). It is initialised already, so neither
        // dispose nor the init hooks may run on it again.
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
      _attachManagersToDependencies();
    }
  }

  T _runFactory() => _runCreatorFactory<T, P>(_creator, this, childRef);

  /// No reader left: drop the cached object now, the next read rebuilds it.
  /// A factory that is still running owns the slot until it returns.
  @override
  void onNoDependents() {
    if (_building || isContainerManaged) return;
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

    final previous = _peek;
    if (previous == null) return false;

    _build();

    final next = _peek;
    if (next == null) return false;
    return identical(previous, next) || previous == next;
  }

  @override
  String toString() {
    return '$T:$hashCode';
  }
}

/// Creation phase of the slot.
enum _SlotPhase {
  /// A build is running; dependents reading the slot are rejected through
  /// [ProviderNotReadyError].
  building,
  ready,
  closed,
}

/// The instance holder: whether an object is on the slot right now, the close
/// timer that ends its life, and the hooks forwarded to [ProviderBase].
///
/// It knows nothing about how an object is built ([_ProviderInstance] does the
/// creating) and nothing about the cache; it only answers "is there an object,
/// and when does it stop being held".
///
/// The slot has exactly two states — an object is on it, or it is empty — and
/// only [_syncSlot], the instance's own `_build` and [_dispose] change them. A
/// provider is released purely by the close timer: nothing here depends on GC,
/// hence deterministic and testable.
mixin _InstanceSlotMixin<T, P> on _Slot<T, P> {
  _SlotPhase _phase = _SlotPhase.building;

  /// The built object; null means the next read builds one.
  Object? _object;

  Object? _error;
  StackTrace? _errorStackTrace;

  /// The object when it is reachable right now. Never creates one, so the
  /// dispose path cannot run a factory for an object nobody asked for.
  T? get _peek => _object as T?;

  @override
  Object? get error => _error;
  StackTrace? get errorStackTrace => _errorStackTrace;
  bool get hasError => _error != null;

  /// Every add and remove of a dependent lands here: the holding decision is
  /// made in one place.
  @override
  void onDependentsChanged() => _syncSlot();

  @override
  bool get isReady => _ready;

  @override
  bool get isClosed => _closed;

  @override
  bool get isContainerManaged => hasManagers;

  @override
  void attachContainer(BuildContext context) {
    final manager = ProviderContainer.maybeOf(context);
    if (manager != null) attachManager(manager);
  }

  @override
  void onManagerAttached(ContainerManagerMixin manager) {
    _cancelTimers();
    _attachManagerToDependencies(manager);
  }

  @override
  void onLastManagerRemoved() {
    _dispose();
  }

  void _attachManagerToDependencies(ContainerManagerMixin manager) {
    final providers = childRef._providers;
    if (providers != null) {
      for (final provider in List.of(providers)) {
        _attachManagerToProvider(provider, manager);
      }
    }
  }

  void _attachManagerToProvider(
    RefListenableMixin provider,
    ContainerManagerMixin manager,
  ) {
    if (provider case final ContainerManagedMixin managed) {
      managed.attachManager(manager);
    }
  }

  void _attachManagersToDependencies() {
    if (!hasManagers) return;
    for (final manager in List.of(_managers)) {
      _attachManagerToDependencies(manager);
    }
  }

  /// The value, building one when the slot is empty, and subscribing whatever
  /// scope is reading right now the way `watchRef(ref)` would.
  @override
  T get value {
    final result = instance;
    _autoHold();
    return result;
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
    if (_peek is! T) build();
    return _peek;
  }

  /// `creator.read()`: outside a build scope it is a one-shot read that only
  /// buys another [grace]; inside `.ns` it auto-holds the current element the
  /// same way `.value` does.
  @override
  T readTemp() {
    final result = instance;
    _autoHold();
    onTempRead();
    return result;
  }

  @override
  @override
  T _readContext(BuildContext context) {
    if (_closed) {
      return creator._slotFor(group, params, key)._readContext(context);
    }
    return _readWith(() => _watchContext(context));
  }

  @override
  T _readRef(Ref ref) {
    if (_closed) {
      return creator._slotFor(group, params, key)._readRef(ref);
    }
    return _readWith(() => _watchRef(ref));
  }

  @override
  @override
  T _readProvider(ProviderBase owner) {
    if (_closed) {
      return creator._slotFor(group, params, key)._readProvider(owner);
    }
    return _readWith(() => _watchProvider(owner));
  }

  @override
  T _readNotifier(ChangeNotifier notifier) {
    if (_closed) {
      return creator._slotFor(group, params, key)._readNotifier(notifier);
    }
    return _readWith(() => _watchNotifier(notifier));
  }

  @override
  @override
  T _readNode(RefNodeMixin<Ref> node) {
    if (_closed) {
      return creator._slotFor(group, params, key)._readNode(node);
    }
    return _readWith(() => _watchNode(node));
  }

  T _readWith(void Function() attach) {
    final result = instance;
    attach();
    _autoHold();
    return result;
  }

  /// Closes an object that leaves the slot for good: replaced by a rebuild, or
  /// dropped when the slot itself closes.
  ///
  /// It detaches the back-pointer and runs the provider's own disposal path,
  /// which triggers `onDispose` and then drops the read edges the object kept
  /// through `watchProvider(this)`.
  void _retire(ProviderBase instance) {
    instance._slot = null;
    instance._disposeInner();
  }

  Duration get grace;

  Timer? _closeTimer;
  var _inGrace = false;

  /// A close parked on a microtask, waiting to see whether a reader comes back.
  var _closeScheduled = false;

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

  /// Puts a freshly built object on the slot.
  void _adopt(T instance) {
    _error = null;
    _errorStackTrace = null;
    _phase = _SlotPhase.ready;
    _object = instance;
  }

  /// The single close path: reached from the close timer and never from a read.
  void _dispose() {
    if (_closed) return;
    _phase = _SlotPhase.closed;
    _cancelTimers();
    final instance = _peek;
    final owned = List<ContainerManagedMixin>.of(_owners);
    releaseManagers();

    _object = null;
    _error = null;
    _errorStackTrace = null;
    _clearDependents();

    if (noplogEnabled) {
      nopLog.w('$T:$params');
    }
    if (instance case ProviderBase i) {
      _retire(i);
      for (final provider in owned) {
        if (provider is RefListenableMixin) {
          (provider as RefListenableMixin)._unmount(i);
        }
      }
    }
    closeNode();
    creator._onRemove(this);
  }

  /// Brings the slot in line with the dependents.
  ///
  /// An owner that is registered holds the object on the slot; with nobody left
  /// the slot closes at the end of the turn. An owner only exists while it is
  /// alive, so "somebody reads it" and "it has to stay" are the same question.
  void _syncSlot() {
    if (_closed || hasManagers) return;

    if (hasDependents) {
      _cancelClose();
      return;
    }

    // No reader left. It does not close right here: an element drops every edge
    // it holds before each rebuild ([NotifyScopeElementMixin.performRebuild]) and
    // takes them back within the same build, so this moment is routinely a hole
    // with a reader coming back in a few hundred microseconds. The close is
    // parked on a microtask instead of a timer — a re-mount cancels it, and a
    // five second window would fail any widget test that tears the tree down.
    _scheduleClose();
  }

  /// Closes the slot once the current event loop turn is over, and only if no
  /// reader showed up in the meantime.
  void _scheduleClose() {
    if (_closeScheduled) return;
    _closeScheduled = true;
    scheduleMicrotask(() {
      _closeScheduled = false;
      if (_closed || hasDependents || hasManagers) return;
      _dispose();
    });
  }

  /// (Re)starts the close countdown. Any owner that shows up pushes the deadline
  /// back to a full [grace], so the window only expires after the last reader is
  /// gone.
  void _armClose() {
    _cancelClose();
    _closeTimer = Timer(grace, () {
      if (!hasManagers) _dispose();
    });
    _enterGrace();
  }

  void _cancelClose() {
    _closeScheduled = false;
    if (_closeTimer == null) return;
    _closeTimer!.cancel();
    _closeTimer = null;
    _leaveGrace();
  }

  void _cancelTimers() {
    _closeScheduled = false;
    _closeTimer?.cancel();
    _closeTimer = null;
    _leaveGrace();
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

  /// A one-shot read is not a dependent, so it holds nothing; what it does is
  /// buy the object another full [grace].
  @override
  void onTempRead() {
    if (_closed || _object == null || !hasNoDependents || hasManagers) {
      return;
    }
    _cancelClose();
    _armClose();
  }
}
