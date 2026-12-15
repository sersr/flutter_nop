part of 'notifier_scope.dart';

/// Cache of provider instances, keyed by `(group, key ?? params)`.
///
/// Creation runs inside a zone carrying the [CreationFrame] stack, which is how
/// [_ProviderInstance] detects a provider that asks for itself. A failed creation
/// is not cached, so the next access retries.
class CreatorMixin<T, P> {
  CreatorMixin(this._factory);

  final T Function(ProviderRefParams<P> ref) _factory;

  /// Cached instances, keyed by `(group, key ?? params)`.
  ///
  /// A plain map on purpose. The cache is the creator's own bookkeeping, and a
  /// notifier here would make every lookup a read that subscribes whoever
  /// happens to be building — a slot is warmed from inside a build, through
  /// `watch(context)`. Only [InstanceManager] needs to hear about the change,
  /// so [_put] and [_remove] report it directly.
  final _caches = <(Object? group, Object? params), _Slot<T, P>>{};

  /// Keeps [InstanceManager]'s set in step with "has at least one slot".
  void _onChanged() {
    if (_caches.isEmpty) {
      InstanceManager._removeCreator(this);
    } else {
      InstanceManager._addCreator(this);
    }
  }

  void _put((Object? group, Object? params) key, _Slot<T, P> slot) {
    _caches[key] = slot;
    _onChanged();
  }

  void _remove((Object? group, Object? params) key) {
    if (_caches.remove(key) != null) {
      _onChanged();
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
      _remove(key);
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
    _put(gKey, instance);
    try {
      instance.build();
    } catch (e) {
      if (noplogEnabled) {
        nopLog.e(e);
      }
      // Drop the half-built instance on failure so the next access retries instead of
      // hitting it forever; the identical check keeps a newer instance from being removed.
      if (identical(_caches[gKey], instance)) {
        _remove(gKey);
      }
      rethrow;
    }
    return instance;
  }
}

/// Provider factory whose parameter is optional.
///
/// This class and [InstanceCreatorParams] are the two ways to declare a cached
/// provider. Everything a caller can do with one:
///
/// ```dart
/// final counter = InstanceCreator<Counter>((ref) => Counter());
///
/// counter.watch(context); // read in a build; the element rebuilds on change
/// counter.watch(ref);     // read through ref; its lifetime ties the instance
/// counter.value();        // peek at what is built, null before that
/// counter.read();         // read without an edge, never rebuilt by a change
/// counter.refresh();      // rebuild the live instance once
/// ```
///
/// {@template nop_creator_shared}
/// The product decides how the slot behaves:
///
/// | | plain value | live node ([RefListenableMixin]) |
/// | --- | --- | --- |
/// | the factory runs | on first read, and again on every rebuild | once per cached slot |
/// | `refresh` / invalidate | runs the factory again, retires the old object, notifies readers when the value differs | nothing; the node notifies its own readers |
/// | a reader gets | the newest value | the same node |
///
/// ```dart
/// // A value: refresh() runs the factory again, readers see the new config.
/// final config = InstanceCreator<Config>((ref) => loadConfig(ref));
///
/// // A node: the factory runs once, the node keeps publishing on its own.
/// final volume = InstanceCreator<ValueNotifierRef<int>>(
///   (ref) => ValueNotifierRef(0),
/// );
/// ```
///
/// Worth knowing:
///
/// - the cache key is `(group, key ?? params)`, and `key` wins when it is given;
/// - the slot owns the product: `watch` only hands it out, a caller
///   never disposes what came back;
/// - a failed creation is not cached, so the next access retries;
/// - holding a node inside the factory (`(ref) => node..hold(ref)`) only feeds
///   its initial value; the slot is what keeps a node alive.
/// {@endtemplate}
final class InstanceCreator<T> extends CreatorMixin<T, void> {
  new(T Function(ProviderRef ref) create) : super((ref) => create(ref));

  /// A factory that never touches the ref, for providers whose creation has no
  /// dependency to declare.
  ///
  /// The provider then has no recreate edge at all: a change upstream never
  /// rebuilds it. What the instance reads later goes through its own
  /// [ProviderBase.selfRef] or `read()`.
  ///
  /// ```dart
  /// final counter = InstanceCreator<Counter>.withoutRef(Counter.new);
  /// ```
  InstanceCreator.withoutRef(T Function() create) : super((_) => create());

  /// {@template nop_creator_watch}
  /// Reads through one ref. A [BuildContext] attaches the element's strong ref:
  /// [ProviderContainerManager] owns it, so the instance stays alive as long as
  /// the element exists and a change rebuilds the element. A [Ref] is used as
  /// is — the caller owns it (`selfRef`, a factory ref), and its lifetime is
  /// what pins the instance.
  /// {@endtemplate}
  T watch(Object obj, {Object? group, Object? key}) {
    if (obj is Ref) {
      return _slotFor(group, null, key).get(obj);
    }
    final ref = ProviderContainerMixin.of(obj).attach(obj, T);
    return _slotFor(group, null, key).get(ref);
  }

  /// {@template nop_creator_value}
  /// The cached instance when it is ready, read without a ref: no edge is
  /// registered and the grace countdown is left alone. Null when nothing has
  /// been built yet or the build is still running — this never creates one.
  /// {@endtemplate}
  T? value({Object? group, Object? key}) {
    final instance = _caches[cacheKey(group, null, key)];
    if (instance == null || !instance.isReady) return null;
    return instance.value;
  }

  /// {@template nop_creator_read}
  /// Reads through a temporary ref: creates the instance on first use and counts
  /// as a read for the grace countdown, but leaves no edge behind, so a change
  /// upstream never rebuilds this reader.
  /// {@endtemplate}
  T read({Object? group, Object? key}) {
    final Ref ref = .tempRef();
    return _slotFor(group, null, key).get(ref);
  }

  /// {@template nop_creator_refresh}
  /// Rebuilds the live instance once, building it first if the slot is empty.
  /// Readers are notified only when the new value differs from the old one.
  /// {@endtemplate}
  void refresh({Object? group, Object? key}) {
    return _slotFor(group, null, key).refresh();
  }
}

/// Provider factory with a required parameter, used as the default cache key.
///
/// The parameterized twin of [InstanceCreator]: the same reads, with the params
/// in front of the named arguments.
///
/// ```dart
/// final user = InstanceCreatorParams<User, String>(
///   (ref) => User(ref.params),
/// );
///
/// user.watch(context, 'abc'); // read in a build; the element rebuilds on change
/// user.watch(ref, 'abc');     // read through ref; its lifetime ties the instance
/// user.value('abc');          // peek at what is built, null before that
/// user.read('abc');           // read without an edge, never rebuilt by a change
/// user.refresh('abc');        // rebuild the live instance once
/// ```
///
/// {@macro nop_creator_shared}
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

  /// {@macro nop_creator_watch}
  T watch(Object obj, P params, {Object? group, Object? key}) {
    if (obj is Ref) {
      return _slotFor(group, params, key).get(obj);
    }
    final ref = ProviderContainerMixin.of(obj).attach(obj, T);
    return _slotFor(group, params, key).get(ref);
  }

  /// {@macro nop_creator_value}
  T? value(P params, {Object? group, Object? key}) {
    final instance = _caches[cacheKey(group, params, key)];
    if (instance == null || !instance.isReady) return null;
    return instance.value;
  }

  /// {@macro nop_creator_read}
  T read(P params, {Object? group, Object? key}) {
    final Ref ref = .tempRef();
    return _slotFor(group, params, key).get(ref);
  }

  /// {@macro nop_creator_refresh}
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
