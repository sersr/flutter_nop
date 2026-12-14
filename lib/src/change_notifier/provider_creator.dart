part of 'notifier_scope.dart';

/// Cache of provider instances, keyed by `(group, key ?? params)`.
///
/// Creation runs inside a zone carrying the [CreationFrame] stack, which is how
/// [_ProviderInstance] detects a provider that asks for itself. A failed creation
/// is not cached, so the next access retries.
class CreatorMixin<T, P> {
  CreatorMixin(this._factory);

  final T Function(ProviderRefParams<P> ref) _factory;
  late final _caches = <(Object? group, Object? params), _Slot<T, P>>{}.aMap
    ..autoHoldEnabled = false
    ..hold(_ref);
  late final _ref = Ref.providerRef(onChanged: _onChanged);
  void _onChanged() {
    if (_caches.isEmpty) {
      InstanceManager._removeCreator(this);
    } else {
      InstanceManager._addCreator(this);
    }
  }

  void refreshAll() {
    for (var item in List.of(_caches.values)) {
      item.refresh();
    }
  }

  (Object?, Object?) cacheKey(Object? group, Object? params, Object? key) {
    return (group, key ?? params);
  }

  void _onRemove(_Slot<T, P> single) {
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

  _Slot<T, P> _slotFor(Object? group, P params, Object? key) {
    final gKey = cacheKey(group, params, key);

    final v = _caches[gKey];
    // A closed slot is never handed out; `_dispose` normally removes it first,
    // so this check is just belt and suspenders.
    if (v != null && !v.isClosed) {
      if (v.isReady) return v;

      // Cached but not fully created yet: the creation path re-entered and asked for it again.
      if (Zone.current[CreationFrame._key] case List<CreationFrame> l
          when l.any((e) => identical(e.provider, v))) {
        throw CircularDependencyError([...l, .new(v, StackTrace.current)]);
      }
      throw ProviderNotReadyError(v, gKey);
    }

    // A product that is a live node owns its change graph, so the slot must
    // only cache it; rebuilding it would replace its identity on every change.
    final _Slot<T, P> instance = _isNodeProduct<T>()
        ? _NodeInstance<T, P>(this, group, params, key)
        : _ProviderInstance<T, P>._(this, group, params, key);
    _caches[gKey] = instance;
    try {
      instance.build();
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

/// Provider factory whose parameter is optional.
///
/// ```dart
/// final counter = InstanceCreator<Counter>((ref) => Counter());
/// counter.hold(ref).value; // create or reuse
/// counter.refresh();   // rebuild the live instance once
/// ```
///
/// `params` takes part in the cache key only while `key` is null.
final class InstanceCreator<T> extends CreatorMixin<T, void> {
  new(T Function(ProviderRef ref) create) : super((ref) => create(ref));

  /// A factory that never touches the ref, for providers whose creation has no
  /// dependency to declare.
  ///
  /// The provider then has no recreate edge at all: a change upstream never
  /// rebuilds it. What the instance reads later goes through its own
  /// [ProviderBase.ref] or `read()`.
  ///
  /// ```dart
  /// final counter = InstanceCreator<Counter>.withoutRef(Counter.new);
  /// ```
  InstanceCreator.withoutRef(T Function() create) : super((_) => create());

  // ProviderHandle<T> get({Object? group, Object? key}) {
  //   return .new(() => _slotFor(group, null, key));
  // }

  T watch(BuildContext context, {Object? group, Object? key}) {
    final container = ProviderContainerMixin.of(context);
    final ref = container.attach(context, T);
    return _slotFor(group, null, key).get(ref);
  }

   T hold(Ref ref, {Object? group, Object? key}) {
    return  _slotFor(group, null, key).get(ref);
  }

  ProviderMixinCallback<T> provider({Object? group, Object? key}) {
    return () => _slotFor(group, null, key);
  }

  T? value({Object? group, Object? key}) {
    final instance = _caches[cacheKey(group, null, key)];
    if (instance == null || !instance.isReady) return null;
    return instance.value;
  }

  T read({Object? group, Object? key}) {
    final Ref ref = .tempRef();
    return _slotFor(group, null, key).get(ref);
  }

  void refresh({Object? group, Object? key}) {
    return _slotFor(group, null, key).refresh();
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

  /// A factory that needs the params but not the ref: the params still pick the
  /// cache key, while creation declares no dependency edge.
  ///
  /// ```dart
  /// final user = InstanceCreatorParams<User, String>.withoutRef(User.new);
  /// ```
  InstanceCreatorParams.withoutRef(T Function(P params) create)
    : super((ref) => create(ref.params));

  // ProviderHandle<T> get(P params, {Object? group, Object? key}) {
  //   return .new(() => _slotFor(group, params, key));
  // }

  T watch(BuildContext context, P params, {Object? group, Object? key}) {
    final container = ProviderContainerMixin.of(context);
    final ref = container.attach(context, T);
    return _slotFor(group, params, key).get(ref);
  }

  T hold(Ref ref, P params, {Object? group, Object? key}) {
    return _slotFor(group, params, key).get(ref);
  }

  ProviderMixinCallback<T> provider(P params, {Object? group, Object? key}) {
    return () => _slotFor(group, params, key);
  }

  T? value(P params, {Object? group, Object? key}) {
    final instance = _caches[cacheKey(group, params, key)];
    if (instance == null || !instance.isReady) return null;
    return instance.value;
  }

  T read(P params, {Object? group, Object? key}) {
    final Ref ref = .tempRef();
    return _slotFor(group, params, key).get(ref);
  }

  void refresh(P params, {Object? group, Object? key}) {
    return _slotFor(group, params, key).refresh();
  }
}

/// Every creator that currently holds at least one cached instance.
///
/// A creator joins when its cache becomes non-empty and leaves when the last
/// slot is dropped, so the set never pins a creator that has nothing cached.
/// [refresh] is the global form of `creator.refresh()`: rebuild every live
/// instance once, e.g. after a locale or settings change.
abstract final class InstanceManager {
  static final creators = <CreatorMixin>{};

  static void refresh() {
    // Snapshot: a rebuild can drop the last slot of a creator, which leaves the
    // set while this walk is still running.
    for (var creator in List.of(creators)) {
      creator.refreshAll();
    }
  }

  static void _addCreator(CreatorMixin obj) {
    creators.add(obj);
  }

  static void _removeCreator(CreatorMixin obj) {
    creators.remove(obj);
  }
}
