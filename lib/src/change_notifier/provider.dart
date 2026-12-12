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

  /// [__instance] keeps the object alive.
  strong,

  /// [_weak] holds it, and only [_weakFinalizer] notices when it is gone.
  weak,
}

/// Creation phase of the slot.
enum _Phase {
  /// A create is running; dependents reading the slot are rejected through
  /// [ProviderNotReadyError].
  creating,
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
/// [_syncHolder], the instance's own `_create`, or [_dispose]. GC may empty the weak
/// slot ([_onWeakGone]) but never decides whether the provider closes: that
/// stays timer-driven, hence deterministic and testable.
mixin _ProviderSlotMixin<T> on ProviderMixin<T> {
  _Phase _phase = _Phase.creating;
  _Hold _hold = _Hold.none;

  /// Only while [_hold] is [_Hold.strong].
  Object? __instance;

  /// Only while [_hold] is [_Hold.weak].
  WeakReference? _weak;

  /// Bumped by every create, so a finalizer callback can prove which object it
  /// was attached to.
  int _gen = 0;
  Finalizer? _weakFinalizer;
  final _weakToken = Object();

  /// The instance when it is reachable right now. Never creates one, so the
  /// dispose path cannot run a factory for an object nobody asked for.
  T? get _peek;
  void _dispose();

  Duration get afterDispose;

  Timer? _demoteTimer;
  Timer? _disposeTimer;
  var _inGrace = false;

  bool get _inited => _phase == _Phase.ready;
  bool get _closed => _phase == _Phase.closed;

  void _init(T instance) {
    assert(!_closed);
    _cancelTimers();
    _phase = _Phase.ready;
    _hold = _Hold.strong;
    if (instance case ProviderBase i) {
      i._instance = this;
      i.onInit();
    }
  }

  /// Brings the slot in line with the dependents. The only place that decides
  /// between strong, weak and empty.
  void _syncHolder() {
    if (_closed) return;

    if (hasNoDependents) {
      _cancelDemote();
      // Nothing depends on an empty slot, so it closes right away; a held
      // object gets the grace window first.
      if (_hold == _Hold.none) {
        _dispose();
      } else {
        _armDispose();
      }
      return;
    }

    // Readers left: hold the object strongly for one more grace window, then
    // let it become collectable.
    _cancelDispose();
    if (_hold == _Hold.strong) _armDemote();
  }

  /// Hands the object to a weak slot so nothing pins it any more.
  void _demote() {
    _demoteTimer = null;
    _maybeLeaveGrace();
    if (_closed) return;
    if (__instance case final Object v) {
      if (!_weakable(v)) {
        // Strings, numbers, bools and records cannot be held weakly (neither
        // WeakReference nor Finalizer accepts them). They carry no identity
        // worth keeping, so drop the value: the next read rebuilds it.
        __instance = null;
        _hold = _Hold.none;
        return;
      }
      _bindWeak(v);
      _weak = .new(v);
      __instance = null;
      _hold = _Hold.weak;
    }
  }

  static bool _weakable(Object v) =>
      v is! String && v is! num && v is! bool && v is! Record;

  /// One finalizer per attach, closing over the generation it watches, so a
  /// late callback from an older object can prove itself stale and return.
  void _bindWeak(Object v) {
    _unbindWeak();
    final gen = _gen;
    _weakFinalizer = Finalizer((_) => _onWeakGone(gen))
      ..attach(v, _weakToken, detach: _weakToken);
  }

  void _unbindWeak() {
    _weakFinalizer?.detach(_weakToken);
    _weakFinalizer = null;
  }

  /// The weakly held object was collected: empty the slot, nothing else.
  void _onWeakGone(int gen) {
    if (gen != _gen || _hold != _Hold.weak || _closed) return;
    _weak = null;
    _hold = _Hold.none;
    _weakFinalizer = null;
    // No strong dependent left, so the state is gone for good: close the slot
    // now instead of waiting for a read that may never come.
    if (hasNoDependents) _dispose();
  }

  /// (Re)starts the demote countdown. Any ref that shows up pushes the deadline
  /// back to a full [afterDispose], so a grace window only ever expires after
  /// the last read.
  void _armDemote() {
    _cancelDemote();
    _demoteTimer = Timer(afterDispose, _demote);
    _enterGrace();
  }

  /// (Re)starts the close countdown, same rule as [_armDemote].
  void _armDispose() {
    _cancelDispose();
    _disposeTimer = Timer(afterDispose, _dispose);
    _enterGrace();
  }

  void _cancelDemote() {
    if (_demoteTimer == null) return;
    _demoteTimer!.cancel();
    _demoteTimer = null;
    _maybeLeaveGrace();
  }

  void _cancelDispose() {
    if (_disposeTimer == null) return;
    _disposeTimer!.cancel();
    _disposeTimer = null;
    _maybeLeaveGrace();
  }

  void _cancelTimers() {
    _demoteTimer?.cancel();
    _demoteTimer = null;
    _disposeTimer?.cancel();
    _disposeTimer = null;
    _maybeLeaveGrace();
  }

  void _maybeLeaveGrace() {
    if (_demoteTimer == null && _disposeTimer == null) _leaveGrace();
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
  /// what it does is buy the object another full [afterDispose], exactly like
  /// the old `_stopTimer(); _startTimer();` pair did.
  @override
  void onTempRead() {
    if (_closed || _hold == _Hold.none || !hasNoDependents) return;
    _cancelDispose();
    _armDispose();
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
/// [holder] (`provider.hold(holder).value`) or `provider.read()` when no edge
/// is wanted. Notifiers read in the factory are tracked by [NotifierMixin].
///
/// ```dart
/// final class SettingController extends ProviderBase {
///   SettingController();
///   static final provider = InstanceCreator((ref) => SettingController());
/// }
/// ```
abstract class ProviderBase with StrongNotifierMixin {
  ProviderBase();

  /// A weak ref owned by this object, for reading other providers with
  /// `hold(holder)`. It never pins them and is closed with the instance.
  final holder = Ref.weakRef();

  _ProviderSlotMixin? _instance;

  bool get mounted => _instance != null && !_instance!._closed;

  @override
  bool get isClosed => !mounted;

  void onInit() {}
  void onReCreate() {}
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
    final v = _provider(group, null as P, key).get(ref);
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
    final v = _provider(group, params, key).get(ref);
    v.addStrong(ref);
    return v;
  }
}

/// Cache of provider instances, keyed by `(group, key ?? params)`.
///
/// Creation runs inside a zone carrying the [CircularType] stack, which is how
/// [_ProviderInstance] detects a provider that asks for itself. A failed creation
/// is not cached, so the next access retries.
class CreatorMixin<T, P> {
  CreatorMixin(this._create);

  final T Function(ProviderRefParams<P> ref) _create;
  final _caches = <(Object? group, Object? params), _ProviderInstance<T, P>>{};

  (Object?, Object?) genKey(Object? group, Object? params, Object? key) {
    return (group, key ?? params);
  }

  T? value({Object? group, P? params, Object? key}) {
    final instance = _caches[genKey(group, params, key)];
    // Values are unavailable while the instance is being created or after a failed
    // creation; return null instead of letting the late field throw
    // LateInitializationError.
    if (instance == null || !instance._inited) return null;
    return instance.value;
  }

  void _onRemove(_ProviderInstance<T, P> single) {
    final key = genKey(single.group, single.params, single.key);
    // Only remove itself, so a delayed dispose can't delete a newer instance
    // created later under the same group.
    if (identical(_caches[key], single)) {
      _caches.remove(key);
    }
  }

  Object? getError({Object? group, Object? key}) {
    return _caches[genKey(group, null, key)]?.error;
  }

  _ProviderInstance<T, P> _provider(Object? group, P params, Object? key) {
    final gKey = genKey(group, params, key);

    final v = _caches[gKey];
    // A closed slot is never handed out; `_dispose` normally removes it first,
    // this is the belt to that suspender.
    if (v != null && !v._closed) {
      if (v._inited) return v;

      // Cached but not fully created yet: the creation path re-entered and asked for it again.
      if (Zone.current[CircularType._key] case List<CircularType> l
          when l.any((e) => identical(e.provider, v))) {
        throw CircularDependencyError([...l, .new(v, StackTrace.current)]);
      }
      throw ProviderNotReadyError(v, gKey);
    }

    final _ProviderInstance<T, P> instance = ._(this, group, params, key);
    _caches[gKey] = instance;
    try {
      instance._create();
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
    return .new(() => _provider(group, null as P, key));
  }

  T watch(BuildContext context, {Object? group, Object? key}) {
    final container = ProviderContainerMixin.of(context);
    final ref = container.attach(context, this);
    return _provider(group, null as P, key).get(ref);
  }

  ProviderHandle<T> hold(Ref ref, {Object? group, Object? key}) {
    return .new(() => _provider(group, null as P, key), ref);
  }

  T read({Object? group, Object? key}) {
    final Ref ref = .tempRef();
    return _provider(group, null as P, key).get(ref);
  }

  void refresh({Object? group, Object? key}) {
    return _provider(group, null as P, key).refresh();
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
    return .new(() => _provider(group, params, key));
  }

  T watch(BuildContext context, P params, {Object? group, Object? key}) {
    final container = ProviderContainerMixin.of(context);
    final ref = container.attach(context, this);
    return _provider(group, params, key).get(ref);
  }

  ProviderHandle<T> hold(Ref ref, P params, {Object? group, Object? key}) {
    return .new(() => _provider(group, params, key), ref);
  }

  T read(P params, {Object? group, Object? key}) {
    final Ref ref = .tempRef();
    return _provider(group, params, key).get(ref);
  }

  void refresh(P params, {Object? group, Object? key}) {
    return _provider(group, params, key).refresh();
  }
}

final class _ProviderInstance<T, P>
    with RefListenerMixin, ProviderMixin<T>, _ProviderSlotMixin<T> {
  new _(this._creator, this.group, this.params, this.key);

  final CreatorMixin<T, P> _creator;
  final Object? group;
  final P params;
  final Object? key;

  late final ProviderRefParams<P> _childRef = ._inner(
    onChanged: markNeedsRecreate,
    params: params,
  );

  Object? _error;
  StackTrace? _errorStackTrace;

  @override
  Duration afterDispose = .new(seconds: 5);

  @override
  T get value => instance;

  /// The instance, building one when the slot is empty.
  ///
  /// All reads land here, so this is the only place that may run the factory;
  /// the lifecycle itself goes through [_peek] and never creates.
  T get instance {
    if (_read() case final T v) return v;
    throw StateError(
      '$this is closed; read it through its creator to build a new one.',
    );
  }

  @override
  T? get _peek => switch (_hold) {
    _Hold.strong => __instance as T?,
    _Hold.weak => _weak?.target as T?,
    _Hold.none => null,
  };

  /// Read path: builds when the slot is empty. Returns `null` once the slot is
  /// closed.
  T? _read() {
    if (_closed) return null;
    if (_peek is! T) _create();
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
      return _creator._provider(group, params, key).get(ref);
    }

    mount(ref);
    return instance;
  }

  @override
  bool refIsValid(Ref ref) {
    return !identical(ref, _childRef);
  }

  @override
  bool get isClosed => _closed;

  /// True while the factory runs. A recreate triggered from inside it (a
  /// dependency notifying its readers) must not re-enter the build.
  var _creating = false;

  void _create() {
    if (_closed) return;

    final wasReady = _inited;
    if (wasReady) {
      // A [ProviderBase] is never rebuilt: its identity carries the state, so
      // a dependency change only re-runs `onReCreate` on it (see
      // [_recreateUnchanged]). Nothing should send one here; if it happens,
      // keep the object instead of replacing it.
      if (_peek is ProviderBase) return;
    }

    // Nothing still attached to an older object may reach the object this call
    // is about to build.
    _cancelTimers();
    _unbindWeak();
    final previous = _peek;
    _weak = null;
    __instance = null;
    _hold = _Hold.none;
    _gen += 1;

    _childRef._detachProviders();
    final wasCreating = _creating;
    _creating = true;
    try {
      _error = null;
      _errorStackTrace = null;
      final instance = __instance = _createInstance();

      if (identical(previous, instance)) {
        // The factory handed back the object that was already on the slot (a
        // value read from a cache). It is initialised already, so neither
        // dispose nor the init hooks may run on it again.
        _hold = _Hold.strong;
      } else {
        _init(instance);
      }
    } catch (e, s) {
      _error = e;
      _errorStackTrace = s;
      if (!wasReady) rethrow;
    } finally {
      _creating = wasCreating;
    }
  }

  T _createInstance() {
    final stack =
        Zone.current[CircularType._key] as List<CircularType>? ??
        <CircularType>[];
    final current = CircularType(this, StackTrace.current);

    if (stack.any((e) => identical(e.provider, this))) {
      throw CircularDependencyError([...stack, current]);
    }

    stack.add(current);

    try {
      return runZoned(
        () => _creator._create(_childRef),
        zoneValues: {CircularType._key: stack},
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
  void onDependentsChanged() => _syncHolder();

  /// No reader left: drop the cached object now, the next read rebuilds it.
  /// A factory that is still running owns the slot until it returns.
  @override
  void onNoDependents() {
    if (_creating) return;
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
      _childRef._detachProviders();
      super.handleRefresh();
    } finally {
      _refreshing = false;
    }
  }

  /// The single close path: reached from the dispose timer, from [_onWeakGone]
  /// when the collected object left nothing behind, and never from a read.
  @override
  void _dispose() {
    if (_closed) return;
    _phase = _Phase.closed;
    _cancelTimers();
    _unbindWeak();

    final instance = _peek;
    __instance = null;
    _weak = null;
    _hold = _Hold.none;
    _error = null;
    _errorStackTrace = null;
    _weakRefs.clear();

    if (noplogEnabled) {
      nopLog.w('$T:[$hashCode] $P:[$params] dispose');
    }
    if (instance case ProviderBase i) {
      i.close();
      i._disposeInner();
      i.holder.dispose();
    }

    _childRef.dispose();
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
    if (_creating) return false;

    final previous = _peek;
    if (previous == null) return false;

    // A [ProviderBase] is never rebuilt: the instance is the identity of the
    // state it carries, and the only way to refresh it is `onReCreate`. Its
    // readers still have to rebuild against the refreshed object.
    if (previous is ProviderBase) {
      previous.onReCreate();
      return false;
    }

    _create();
    // The rebuild leaves the object in the strong slot; hand it back to the
    // normal weak path.
    _syncHolder();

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
final class CircularType {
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

  String get current => provider.toString();

  String? _position;
  String get position => _position ??= _parsePosition(_trace);

  @override
  String toString() {
    return '$current $position';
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
  final List<CircularType> list;

  @override
  String toString() {
    final buf = StringBuffer();
    final last = list.last;
    final it = list.iterator;
    while (it.moveNext()) {
      final item = it.current;
      if (item.current == last.current) {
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

// /// Gives a [State] a [ProviderRef] that rebuilds it when a provider changes.
// ///
// /// Read providers through `ref` in `build`; it is closed with the state.
// mixin ProviderStateMixin<T extends StatefulWidget> on State<T> {
//   late final ref = ProviderRef._inner(onChanged: _onChanged);

//   void _onChanged() {
//     if (noplogEnabled) nopLog.w(runtimeType);
//     setState(() {});
//   }

//   @override
//   void initState() {
//     ref._resolveManager(context);
//     super.initState();
//   }

//   @override
//   void dispose() {
//     ref.dispose();
//     super.dispose();
//   }
// }
