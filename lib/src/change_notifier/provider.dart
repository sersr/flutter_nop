part of 'notifier_scope.dart';

/// Dependency bookkeeping shared by one provider instance.
///
/// Two kinds of dependents: strong ([Ref]s that own a lifetime, e.g. a
/// [ProviderRef]) and weak (one-shot readers, kept as [WeakReference] so they
/// cannot pin
/// the provider). [markNeedsRecreate] walks the strong ones so they rebuild in
/// turn; a change of the set itself is reported through `onDependentsChanged`.
///
/// `T get value` and `T get(Ref ref)` are the read API.
mixin ProviderMixin<T> {
  /// Refs that own a lifetime: they are kept alive and notified on recreate.
  final _strongRefs = <Ref>{};

  /// Refs that must not pin the provider, keyed by [Ref._cacheKey] and held
  /// through a [WeakReference] so they can be collected. Entries are dropped by
  /// [_weakRefFinalizer] once the ref dies.
  final _weakRefs = <Object, WeakReference<Ref>>{};

  late final _weakRefFinalizer = Finalizer<Object>(removeWeakDependent);
  var _isDirty = false;

  bool get hasDependents => _strongRefs.isNotEmpty || _weakRefs.isNotEmpty;

  bool get hasNoDependents => _strongRefs.isEmpty && _weakRefs.isEmpty;

  bool get isDirty => _isDirty;

  T get value;
  T get(Ref ref);

  /// `true` only when this provider has no strong reference at all.
  ///
  /// It is `false` as soon as one dependent is registered as a strong
  /// dependency; it is `true` when every dependent is a weak reference
  /// (`Ref.weakRef` / `WeakRef` / a disposed or closed `Ref`), or when the weak
  /// ones are already collected (`WeakReference.target` is `null`).
  bool get isWeakRef {
    if (_strongRefs.isNotEmpty) return false;
    if (_weakRefs.isEmpty) return false;
    return _weakRefs.values.every((e) => e.target?.isWeakRef != false);
  }

  void addDependent(Ref ref) {
    assertWeakDependents();
    if (ref.isWeakRef) {
      if (_weakRefs.containsKey(ref._cacheKey)) {
        return;
      }
      _weakRefs[ref._cacheKey] = .new(ref);
      _weakRefFinalizer.attach(ref, ref._cacheKey, detach: ref._cacheKey);
      onDependentsChanged();
      return;
    }

    if (_strongRefs.add(ref)) {
      onDependentsChanged();
    }
  }

  void removeDependent(Ref ref) {
    assertWeakDependents();
    if (_strongRefs.remove(ref)) {
      onDependentsChanged();
    } else {
      final v = _weakRefs.remove(ref._cacheKey);
      if (v != null) {
        _weakRefFinalizer.detach(ref._cacheKey);
        onDependentsChanged();
      }
    }
  }

  void removeWeakDependent(Object key) {
    assertWeakDependents();
    final v = _weakRefs.remove(key);
    if (v != null) {
      onDependentsChanged();
    }
  }

  @pragma('vm:prefer-inline')
  void assertWeakDependents() {
    assert(() {
      if (_weakRefs.isEmpty) return true;
      return _weakRefs.values.every(
        (e) => e.target == null || e.target!.isWeakRef,
      );
    }());
  }

  void markNeedsRecreate() {
    if (_isDirty) return;
    _isDirty = true;
    assertWeakDependents();

    final list = List.of(_strongRefs);
    for (var item in list) {
      item.markDirty();
    }
  }

  void markRecreated() {
    _isDirty = false;
  }

  void onDependentsChanged() {}
  void handleRefresh();
  void refresh() => handleRefresh();
}

/// Instance lifecycle: creation flags, the disposal grace timer and the hooks
/// forwarded to [ProviderBase].
mixin _ProviderInstanceMixin<T, P> on ProviderMixin<T> {
  var _inited = false;
  var _closed = false;

  T? get _instanceRef;
  Duration get afterDispose;
  P get params;

  Timer? _timer;

  void _init() {
    assert(!_closed);
    _stopTimer();
    if (_instanceRef case ProviderBase i) {
      i._instance = this;
      i.onInit();
    }
    _inited = true;
  }

  void _startTimer() {
    if (_closed) return;
    if (_timer case var t? when t.isActive) return;
    _timer?.cancel();
    _timer = Timer(afterDispose, _dispose);
    if (_instanceRef case ProviderBase i) {
      i.onStartTimer();
    }
  }

  void _stopTimer() {
    if (_timer case var t? when t.isActive) {
      if (_instanceRef case ProviderBase i) {
        i.onStopTimer();
      }
    }
    _timer?.cancel();
    _timer = null;
  }

  @override
  void handleRefresh() {
    if (_closed) return;
    if (_instanceRef case ProviderBase i) {
      i.onRefresh();
    }
  }

  void _dispose() {
    if (_closed) return;
    _closed = true;

    Log.w('$T:[$hashCode] $P:[$params] dispose');
    if (_instanceRef case ProviderBase i) {
      i.close();
      i.onDispose();
    }

    if (_instanceRef case AlScopeManager a) {
      a.disposeScope();
    }
  }
}

/// Base class for objects built by an [InstanceCreator].
///
/// It keeps the [ref] that created it and receives the lifecycle hooks.
///
/// ```dart
/// final class SettingController extends ProviderBase {
///   SettingController(super.ref);
///   static final provider = InstanceCreator(SettingController.new);
/// }
/// ```
abstract class ProviderBase with AlScopeManager, StrongNotifierMixin {
  ProviderBase(this.ref);

  _ProviderInstanceMixin? _instance;

  final Ref ref;

  bool get mounted => _instance != null && !_instance!._closed;

  bool get singleInstance => false;

  void onInit() {}
  void onReCreate() {}
  void onStartTimer() {}
  void onStopTimer() {}

  void onRefresh() {}
  void onDispose() {}
}

extension StrongValueNotifierExt<T extends StrongNotifierMixin, P>
    on InstanceCreator<T, P> {
  T ref({String? group, Object? key}) {
    final Ref ref = WeakRef();
    final v = get(ref, group: group, key: key);
    v.addStrong(ref);
    return v;
  }
}

extension StrongValueNotifierParamsExt<
  T extends StrongNotifierMixin,
  P extends Object
>
    on InstanceCreatorParams<T, P> {
  T ref(P params, {Ref? ref, String? group, Object? key}) {
    final Ref weakRef = ref ?? .weakRef();
    final v = get(weakRef, params, group: group, key: key);
    if (weakRef.isWeakRef) v.addStrong(weakRef);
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

  _ProviderInstance<T, P> _provider(Object? group, P params, Object? key) {
    final gKey = genKey(group, params, key);

    final v = _caches[gKey];
    if (v != null) {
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
    } catch (_) {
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

/// Provider factory whose parameter is optional.
///
/// ```dart
/// final counter = InstanceCreator<Counter, void>((ref) => Counter());
/// counter.get(ref);  // create or reuse
/// counter.refresh();   // re-run the hooks of the live instance
/// ```
///
/// `params` takes part in the cache key only while `key` is null.
final class InstanceCreator<T, P extends Object?> extends CreatorMixin<T, P> {
  new(T Function(ProviderRef ref) super.create);

  T get(Ref ref, {Object? group, Object? key}) {
    return _provider(group, null as P, key).get(ref);
  }

  ProviderMixin<T> provider(Ref ref, {Object? group, Object? key}) {
    return _provider(group, null as P, key).._mount(ref);
  }

  Object? getError(Ref ref, {Object? group, Object? key}) {
    return _caches[genKey(group, null, key)]?.error;
  }

  void refresh({Object? group, Object? key}) {
    return _provider(group, null as P, key).refresh();
  }
}

/// Provider factory with a required parameter, used as the default cache key.
///
/// ```dart
/// final user = InstanceCreatorParams<User, String>(User.new);
/// user.get(ref, 'abc'); // cache key ('abc')
/// user.refresh('abc');
/// ```
final class InstanceCreatorParams<T, P extends Object>
    extends CreatorMixin<T, P> {
  new(super.create);

  T get(Ref ref, P params, {Object? group, Object? key}) {
    return _provider(group, params, key).get(ref);
  }

  ProviderMixin<T> provider(Ref ref, P params, {Object? group, Object? key}) {
    return _provider(group, params, key).._mount(ref);
  }

  Object? getError(Ref ref, P params, {Object? group, Object? key}) {
    return _caches[genKey(group, params, key)]?.error;
  }

  void refresh(P params, {Object? group, Object? key}) {
    return _provider(group, params, key).refresh();
  }
}

final class _ProviderInstance<T, P>
    with ProviderMixin<T>, _ProviderInstanceMixin<T, P>, NotifierMixin {
  new _(this._creator, this.group, this.params, this.key);

  final CreatorMixin<T, P> _creator;
  final Object? group;
  @override
  final P params;
  final Object? key;

  late final ProviderRefParams<P> _childRef = ._inner(
    onChanged: markNeedsRecreate,
    params: params,
  );

  T? __instance;
  Object? _error;
  StackTrace? _errorStackTrace;

  @override
  Duration afterDispose = .new(seconds: 5);

  @override
  T get value => instance;

  T get instance => _instanceRef as T;

  @override
  T? get _instanceRef {
    assert(_inited || isWeakRef || __instance is T);
    if (_isDirty && !_closed) _create();

    if (isWeakRef) {
      return _reference?.target as T? ?? __instance;
    }
    return __instance;
  }

  Object? get error => _error;
  StackTrace? get errorStackTrace => _errorStackTrace;
  bool get hasError => _error != null;

  @override
  T get(Ref ref) {
    assert(!identical(ref, _childRef));
    _mount(ref);
    return instance;
  }

  void _mount(Ref ref) {
    if (_closed) return;
    if (!identical(ref, _childRef)) {
      ref._dependOn(this);
    }
  }

  void _create() {
    if (_inited) {
      if (!_isDirty) return;
      if (__instance case ProviderBase i when i.singleInstance) {
        i.onReCreate();
        markRecreated();
        return;
      }
    }

    markRecreated();
    _childRef._detachProviders();
    clear();
    try {
      _error = null;
      _errorStackTrace = null;
      T? i;
      if (_inited) i = __instance;
      __instance = _createInstance();

      if (i case ProviderBase i) {
        i.close();
        i.onDispose();
      }
      if (i case AlScopeManager m) {
        m.disposeScope();
      }

      _init();
    } catch (e, s) {
      _error = e;
      _errorStackTrace = s;
      if (!_inited) rethrow;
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
        zoneValues: {CircularType._key: stack, ...zoneValues},
      );
    } finally {
      if (identical(stack.last, current)) stack.removeLast();
    }
  }

  WeakReference? _reference;
  final _finalKey = Object();
  late final _finalInstance = Finalizer(_onObjectDispose);

  void _onObjectDispose(v) {
    _dispose();
  }

  void _updateRef() {
    _finalInstance.detach(_finalKey);
    if (!isWeakRef) {
      _timerRef?.cancel();
      _timerRef = null;
      final ref = _reference?.target;
      if (ref case T? v) {
        __instance ??= v;
      }

      _reference = null;
      return;
    }

    _startRefTimer();
  }

  Timer? _timerRef;
  void _startRefTimer() {
    if (_closed) return;
    if (_timerRef case var t? when t.isActive) return;

    _timerRef?.cancel();
    _timerRef = Timer(afterDispose, _checkRef);
  }

  void _checkRef() {
    if (!isWeakRef) {
      _finalInstance.detach(_finalKey);
      return;
    }

    if (__instance case Object v) {
      _reference = .new(v);
      _finalInstance.attach(v, _finalKey, detach: _finalKey);
      __instance = null;
    }
  }

  @override
  void onDependentsChanged() {
    _updateRef();
    if (hasNoDependents) {
      _startTimer();
    } else {
      _stopTimer();
    }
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

  @override
  void _dispose() {
    if (_closed) return;
    super._dispose();
    clear();
    _childRef.dispose();
    _creator._onRemove(this);
  }

  @override
  void markDirty() {
    markNeedsRecreate();
  }

  @override
  bool get enabled => !_closed;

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

/// Gives a [State] a [ProviderRef] that rebuilds it when a provider changes.
///
/// Read providers through `ref` in `build`; it is closed with the state.
mixin ProviderStateMixin<T extends StatefulWidget> on State<T> {
  late final ref = ProviderRef._inner(onChanged: _onChanged);
  void _onChanged() {
    setState(() {});
  }

  @override
  void initState() {
    ref._resolveManager(context);
    super.initState();
  }

  @override
  void dispose() {
    ref.dispose();
    super.dispose();
  }
}
