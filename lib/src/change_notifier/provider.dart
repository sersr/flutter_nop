part of 'notifier_scope.dart';

/// Dependency bookkeeping shared by one provider instance.
///
/// There is only one kind of dependent: a weak reader, kept as a
/// [WeakReference] so it never pins the provider. [markNeedsRecreate] walks
/// them so they rebuild in turn; a change of the set itself is reported
/// through `onDependentsChanged`.
///
/// `T get value` and `T get(Ref ref)` are the read API.
mixin ProviderMixin<T> on RefListenerMixin {
  T get value;
  T get(Ref ref);

  void refresh() => handleRefresh();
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
/// [_syncSlot], the instance's own `_build`, or [_dispose]. GC may empty the weak
/// slot ([_onWeakCollected]) but never decides whether the provider closes: that
/// stays timer-driven, hence deterministic and testable.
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
  /// the object kept through [ProviderBase.holder].
  void _retire(ProviderBase instance) {
    instance._slot = null;
    instance.close();
    instance._disposeInner();
    instance.holder.dispose();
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

  @override
  void handleRefresh() {
    if (_closed) return;
    // Refresh the live object only: a refresh must never build one.
    if (_peek case ProviderBase i) {
      i.onRefresh();
    }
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

/// Base class for parameterized objects built by an [InstanceCreatorParams].
///
/// The [params] used as the cache key are also available here, so the object
/// can read them without receiving a [Ref].
///
/// ```dart
/// final class EditorController extends ProviderParamsBase<(int?, String?)> {
///   EditorController(super.params);
/// }
/// ```
abstract class ProviderParamsBase<P extends Object> extends ProviderBase {
  ProviderParamsBase(this.params);

  final P params;
}

/// Base class for objects built by an [InstanceCreator].
///
/// A `ProviderBase` instance does not receive the factory's ref. The factory
/// still gets one for provider-to-provider edges; methods read through
/// [holder] (`provider.hold(holder)`, or `notifier.hold(holder)` for a notifier)
/// or `provider.read()` when no edge is wanted. Every edge is explicit: reading
/// `.value` directly subscribes to nothing.
///
/// ```dart
/// final class SettingController extends ProviderBase {
///   SettingController();
///   static final provider = InstanceCreator((ref) => SettingController());
/// }
/// ```
abstract class ProviderBase with StrongNotifierMixin {
  ProviderBase();

  /// A ref owned by this object, for reading other providers and notifiers
  /// with `hold(holder)`.
  ///
  /// Reading through it records the normal weak edge. It is the only way this
  /// object can be told that something it depends on changed, so it carries an
  /// `onChanged` that marks the slot for recreation: the slot rebuilds its
  /// object, and a rebuild hands back a new instance. It never pins anything
  /// and is closed with the instance.
  late final ProviderRef holder = ProviderRef._inner(onChanged: _markSelfDirty);

  void _markSelfDirty() => _slot?.markNeedsRecreate();

  _InstanceSlotMixin? _slot;

  bool get mounted => _slot != null && !_slot!._closed;

  @override
  bool get isClosed => !mounted;

  void onInit() {}
  void onStartTimer() {}
  void onStopTimer() {}

  void onRefresh() {}
  @pragma('vm:prefer-inline')
  void _disposeInner() {
    onDispose();
  }

  void onDispose() {}
}

extension StrongValueNotifierExt<T extends StrongNotifierMixin, P>
    on InstanceCreator<T, P> {
  T ref({String? group, Object? key}) {
    final WeakRef ref = .new();
    final v = _slotFor(group, null as P, key).get(ref);
    v.addStrong(ref);
    return v;
  }
}

extension StrongValueNotifierParamsExt<
  T extends StrongNotifierMixin,
  P extends Object
>
    on InstanceCreatorParams<T, P> {
  T ref(P params, {String? group, Object? key, Object? info}) {
    final WeakRef ref = .new();
    ref.debugInfo = info;
    final v = _slotFor(group, params, key).get(ref);
    v.addStrong(ref);
    return v;
  }
}

/// Cache of provider instances, keyed by `(group, key ?? params)`.
///
/// Creation runs inside a zone carrying the [CreationFrame] stack, which is how
/// [_ProviderInstance] detects a provider that asks for itself. A failed creation
/// is not cached, so the next access retries.
class CreatorMixin<T, P> {
  CreatorMixin(this._factory);

  final T Function(ProviderRefParams<P> ref) _factory;
  final _caches = <(Object? group, Object? params), _ProviderInstance<T, P>>{};

  (Object?, Object?) cacheKey(Object? group, Object? params, Object? key) {
    return (group, key ?? params);
  }

  T? value({Object? group, P? params, Object? key}) {
    final instance = _caches[cacheKey(group, params, key)];
    // Values are unavailable while the instance is being created or after a failed
    // creation; return null instead of letting the late field throw
    // LateInitializationError.
    if (instance == null || !instance._ready) return null;
    return instance.value;
  }

  void _onRemove(_ProviderInstance<T, P> single) {
    final key = cacheKey(single.group, single.params, single.key);
    // Only remove itself, so a delayed dispose can't delete a newer instance
    // created later under the same group.
    if (identical(_caches[key], single)) {
      _caches.remove(key);
    }
  }

  Object? getError({Object? group, Object? key}) {
    return _caches[cacheKey(group, null, key)]?.error;
  }

  _ProviderInstance<T, P> _slotFor(Object? group, P params, Object? key) {
    final gKey = cacheKey(group, params, key);

    final v = _caches[gKey];
    // A closed slot is never handed out; `_dispose` normally removes it first,
    // this is the belt to that suspender.
    if (v != null && !v._closed) {
      if (v._ready) return v;

      // Cached but not fully created yet: the creation path re-entered and asked for it again.
      if (Zone.current[CreationFrame._key] case List<CreationFrame> l
          when l.any((e) => identical(e.provider, v))) {
        throw CircularDependencyError([...l, .new(v, StackTrace.current)]);
      }
      throw ProviderNotReadyError(v, gKey);
    }

    final _ProviderInstance<T, P> instance = ._(this, group, params, key);
    _caches[gKey] = instance;
    try {
      instance._build();
    } catch (e) {
      if (noplogEnabled) {
        nopLog.e(e);
      }
      // Drop the half-built instance on failure so the next access retries instead of
      // hitting it forever; the identical check keeps a newer instance from being removed.
      if (identical(_caches[gKey], instance)) {
        _caches.remove(gKey);
      }
      rethrow;
    }
    return instance;
  }
}

/// What `get()` / `hold()` hand back: the provider, plus the [ref] the read
/// came through.
///
/// [value] reads again through that ref, so a read here records the dependency;
/// [dispose] closes the ref. It does not own the provider — the dependents and
/// the holder slot do.
final class ProviderHandle<T> {
  new(this.provider, [Ref? ref]) : ref = ref ?? .weakRef();

  final ProviderMixin<T> Function() provider;
  final Ref ref;

  T get value => provider().get(ref);

  T watch(BuildContext context) {
    assert(context.mounted && context is Element, Log.w(context));
    final attached = ref.attach(context, this);
    return provider().get(attached);
  }

  void refresh() {
    provider().refresh();
  }

  void addListener(VoidCallback listener) {
    ref.addListener(listener);
  }

  void removeListener(VoidCallback listener) {
    ref.removeListener(listener);
  }

  void dispose() {
    ref.dispose();
  }
}

/// Provider factory whose parameter is optional.
///
/// ```dart
/// final counter = InstanceCreator<Counter, void>((ref) => Counter());
/// counter.hold(ref).value; // create or reuse
/// counter.refresh();   // re-run the hooks of the live instance
/// ```
///
/// `params` takes part in the cache key only while `key` is null.
final class InstanceCreator<T, P extends Object?> extends CreatorMixin<T, P> {
  new(T Function(ProviderRef ref) create) : super((ref) => create(ref));

  ProviderHandle<T> get({Object? group, Object? key}) {
    return .new(() => _slotFor(group, null as P, key));
  }

  T watch(BuildContext context, {Object? group, Object? key}) {
    final container = ProviderContainerMixin.of(context);
    final ref = container.attach(context, this);
    return _slotFor(group, null as P, key).get(ref);
  }

  ProviderHandle<T> hold(Ref ref, {Object? group, Object? key}) {
    return .new(() => _slotFor(group, null as P, key), ref);
  }

  T read({Object? group, Object? key}) {
    final Ref ref = .tempRef();
    return _slotFor(group, null as P, key).get(ref);
  }

  void refresh({Object? group, Object? key}) {
    return _slotFor(group, null as P, key).refresh();
  }
}

/// Provider factory with a required parameter, used as the default cache key.
///
/// ```dart
/// final user = InstanceCreatorParams<User, String>(
///   (ref) => User(ref.params),
/// );
/// user.hold(ref, 'abc').value; // cache key ('abc')
/// user.refresh('abc');
/// ```
final class InstanceCreatorParams<T, P extends Object>
    extends CreatorMixin<T, P> {
  new(T Function(ProviderRefParams<P> ref) create)
    : super((ref) => create(ref));

  ProviderHandle<T> get(P params, {Object? group, Object? key}) {
    return .new(() => _slotFor(group, params, key));
  }

  T watch(BuildContext context, P params, {Object? group, Object? key}) {
    final container = ProviderContainerMixin.of(context);
    final ref = container.attach(context, this);
    return _slotFor(group, params, key).get(ref);
  }

  ProviderHandle<T> hold(Ref ref, P params, {Object? group, Object? key}) {
    return .new(() => _slotFor(group, params, key), ref);
  }

  T read(P params, {Object? group, Object? key}) {
    final Ref ref = .tempRef();
    return _slotFor(group, params, key).get(ref);
  }

  void refresh(P params, {Object? group, Object? key}) {
    return _slotFor(group, params, key).refresh();
  }
}

final class _ProviderInstance<T, P>
    with
        RefListenerMixin,
        RefNodeMixin<ProviderRefParams<P>>,
        ProviderMixin<T>,
        _InstanceSlotMixin<T> {
  new _(this._creator, this.group, this.params, this.key);

  final CreatorMixin<T, P> _creator;
  final Object? group;
  final P params;
  final Object? key;

  /// The factory receives typed params, so the node's own ref carries them.
  @override
  ProviderRefParams<P> createChildRef() {
    return ._inner(onChanged: markDirty, params: params);
  }

  Object? _error;
  StackTrace? _errorStackTrace;

  @override
  Duration grace = .new(seconds: 5);

  @override
  T get value => instance;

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
    return instance;
  }

  @override
  bool get isClosed => _closed;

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
        // carries hooks and a `holder`, so it has to be closed properly.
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

  T _runFactory() {
    final stack =
        Zone.current[CreationFrame._key] as List<CreationFrame>? ??
        <CreationFrame>[];
    final current = CreationFrame(this, StackTrace.current);

    if (stack.any((e) => identical(e.provider, this))) {
      throw CircularDependencyError([...stack, current]);
    }

    stack.add(current);

    try {
      return runZoned(
        () => _creator._factory(childRef),
        zoneValues: {CreationFrame._key: stack},
      );
    } catch (e) {
      if (noplogEnabled) {
        nopLog.e(e);
      }
      rethrow;
    } finally {
      if (identical(stack.last, current)) stack.removeLast();
    }
  }

  @override
  void onDependentsChanged() => _syncSlot();

  /// No reader left: drop the cached object now, the next read rebuilds it.
  /// A factory that is still running owns the slot until it returns.
  @override
  void onNoDependents() {
    if (_building) return;
    _dispose();
  }

  /// Guards [handleRefresh] against `onRefresh` refreshing itself, which would
  /// otherwise recurse through the ref -> instance -> hook chain.
  var _refreshing = false;

  @override
  void handleRefresh() {
    if (_refreshing) return;
    _refreshing = true;
    try {
      childRef._detachProviders();
      super.handleRefresh();
    } finally {
      _refreshing = false;
    }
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
      nopLog.w('$T:[$hashCode] $P:[$params] dispose');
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

/// One frame of the creation stack: which provider, and where it was asked for.
final class CreationFrame {
  new(this.provider, this._trace);

  static final _key = Object();

  /// Source location of a stack frame; handles VM's `package:x.dart:1:2`
  /// and web's `packages/x.dart 1:2`.
  static final _location = RegExp(
    r'(package:[^\s():]+|packages/[^\s():]+|file:///[^\s():]+|[^\s():]+\.dart)',
  );
  static final _lineCol = RegExp(r'^[:\s]+(\d+):(\d+)');
  static const _packagesPrefix = 'packages/';

  final Object provider;

  final StackTrace _trace;

  String get name => provider.toString();

  String? _position;
  String get position => _position ??= _parsePosition(_trace);

  @override
  String toString() {
    return '$name $position';
  }

  /// Walk down the stack, skipping frames from this package (flutter_nop),
  /// and return the first real external caller.
  static String _parsePosition(StackTrace trace) {
    if (!debugMode) return '';

    for (final frame in LineSplitter.split(trace.toString())) {
      if (frame.contains('(dart:')) continue;
      final match = _location.firstMatch(frame);
      if (match == null) continue; // e.g. <asynchronous suspension>

      var path = match.group(1)!;
      if (path.startsWith(_packagesPrefix)) {
        path = 'package:${path.substring(_packagesPrefix.length)}';
      }
      if (path.contains('package:flutter_nop/') ||
          path.contains('flutter_nop/lib/')) {
        continue;
      }

      final lineCol = _lineCol.firstMatch(frame.substring(match.end));
      return lineCol == null
          ? '($path)'
          : '($path:${lineCol.group(1)}:${lineCol.group(2)})';
    }
    return '';
  }
}

/// Thrown when a provider ends up asking for itself while it is being created.
///
/// [list] is the creation stack in order; the last entry is the provider that
/// was requested again.
class CircularDependencyError extends Error {
  new(this.list);
  final List<CreationFrame> list;

  @override
  String toString() {
    final buf = StringBuffer();
    final last = list.last;
    final it = list.iterator;
    while (it.moveNext()) {
      final item = it.current;
      if (item.name == last.name) {
        buf.write('* ');
      }

      buf.write(item);
      if (item != last) {
        buf.writeln();
      }
    }
    return '''
CircularDependencyError:
$buf
''';
  }
}

/// Thrown when a provider is accessed again before its creation has finished
/// (outside of a circular dependency).
class ProviderNotReadyError extends Error {
  new(this.instance, this.group);

  /// The instance that has not finished creating.
  final Object instance;

  /// The group the instance belongs to.
  final Object? group;

  @override
  String toString() {
    return '''
ProviderNotReadyError: provider is still being created and cannot be accessed again.
provider: $instance
group: ${group ?? 'null'}
Likely causes:
 - create obtains itself, directly or indirectly;
 - create is asynchronous and the provider is accessed before it completes.
''';
  }
}
