part of 'notifier_scope.dart';

/// Deterministic lifetime boundary for objects owned by one page.
///
/// A scope holds strong references to the objects created through it. When the
/// page is disposed, [dispose] releases those objects in reverse creation order:
/// [ProviderBase.onDispose], [ChangeNotifier.dispose] (including [Ref.dispose]),
/// nested [PageScope]s and any custom cleanups registered with [addCleanup].
///
/// Objects shared across pages belong in an app-level scope instead.
final class PageScope {
  PageScope({this.debugLabel, this.groupId});

  final String? debugLabel;
  final Object? groupId;

  static final _scopesByNavigator = Expando<List<WeakReference<PageScope>>>();

  static void _registerScope(BuildContext context, PageScope scope) {
    final navigator = context.findAncestorStateOfType<NavigatorState>();
    if (navigator == null) return;
    (_scopesByNavigator[navigator] ??= <WeakReference<PageScope>>[]).add(
      WeakReference(scope),
    );
    scope._registeredNavigators.add(navigator);
  }

  static PageScope? maybeOf(BuildContext context) {
    final scope = PageScopeProvider.maybeOf(context);
    if (scope != null) return scope;
    final navigator = context.findAncestorStateOfType<NavigatorState>();
    if (navigator == null) return null;
    final fallback = _scopeFromNavigator(navigator);
    if (fallback != null) return fallback;
    final rootNavigator = context.findRootAncestorStateOfType<NavigatorState>();
    if (rootNavigator == null || rootNavigator == navigator) return null;
    return _scopeFromNavigator(rootNavigator);
  }

  static PageScope? _scopeFromNavigator(NavigatorState navigator) {
    final scopes = _scopesByNavigator[navigator];
    if (scopes == null) return null;
    for (var i = scopes.length - 1; i >= 0; i--) {
      final target = scopes[i].target;
      if (target == null || target.isDisposed) continue;
      return target;
    }
    return null;
  }

  static PageScope of(BuildContext context) {
    final scope = maybeOf(context);
    if (scope == null) {
      throw FlutterError(
        'PageScope.of() called with a context that does not contain a '
        'ProviderContainer.',
      );
    }
    return scope;
  }

  final _objects = <(Object creator, Object? key), Object>{};
  final _disposers = <void Function()>[];
  final _sharedLeases = <_SharedEntry>{};
  final _disposedValues = Set<Object>.identity();
  final _registeredNavigators = <NavigatorState>[];
  var _disposed = false;

  bool get isDisposed => _disposed;

  int get length => _objects.length;

  /// Returns the object cached for [creator] and [key], creating it on first use.
  T read<T extends Object>(Object creator, Object? key, T Function() create) {
    _ensureActive();
    final cacheKey = (creator, key);
    if (_objects[cacheKey] case final existing?) return existing as T;

    final instance = create();
    _objects[cacheKey] = instance;
    if (instance is ProviderBase) {
      instance._pageScope = this;
      try {
        instance.onInit();
      } catch (_) {
        _objects.remove(cacheKey);
        instance._pageScope = null;
        rethrow;
      }
    }
    _disposers.add(() => _disposeValue(instance));
    return instance;
  }

  /// Peeks at an existing object without creating one.
  T? value<T extends Object>(Object creator, Object? key) {
    _ensureActive();
    return _objects[(creator, key)] as T?;
  }

  void _retainShared(_SharedEntry entry) {
    _ensureActive();
    if (!_sharedLeases.add(entry)) return;
    entry._retain();
    _disposers.add(() {
      _sharedLeases.remove(entry);
      entry._release();
    });
  }

  /// Registers a custom cleanup that runs when this scope is disposed.
  ///
  /// If the scope is already disposed, [cleanup] runs immediately so a late
  /// registration cannot leak the resource.
  void addCleanup(void Function() cleanup) {
    if (_disposed) {
      _runCleanup(cleanup);
      return;
    }
    _disposers.add(cleanup);
  }

  /// Releases everything owned by this scope. Safe to call more than once.
  void dispose() {
    if (_disposed) return;
    _disposed = true;

    final disposers = _disposers.reversed.toList();
    _disposers.clear();
    _objects.clear();
    for (final disposer in disposers) {
      _runCleanup(disposer);
    }
    _sharedLeases.clear();
    _disposedValues.clear();
    for (final navigator in _registeredNavigators) {
      _unregisterScopeFrom(navigator, this);
    }
    _registeredNavigators.clear();
  }

  static void _unregisterScopeFrom(NavigatorState navigator, PageScope scope) {
    _scopesByNavigator[navigator]?.removeWhere(
      (entry) => identical(entry.target, scope),
    );
  }

  void _ensureActive() {
    if (_disposed) {
      throw StateError(
        'PageScope${debugLabel == null ? '' : '($debugLabel)'} is disposed.',
      );
    }
  }

  void _runCleanup(void Function() cleanup) {
    try {
      cleanup();
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'flutter_nop',
          context: ErrorDescription('while disposing a PageScope'),
        ),
      );
    }
  }

  void _disposeValue(Object value) {
    if (!_disposedValues.add(value)) return;
    _disposeScopeValue(value);
  }
}

void _disposeScopeValue(Object value) {
  switch (value) {
    case ProviderBase provider:
      provider._pageScope = null;
      provider.onDispose();
    case ChangeNotifier notifier:
      notifier.dispose();
    case PageScope scope:
      scope.dispose();
  }
}

final class _SharedEntry {
  _SharedEntry(this.value, this.onLastRelease);

  final Object value;
  final void Function() onLastRelease;
  var _leases = 0;

  void _retain() => _leases++;

  void _release() {
    if (--_leases > 0) return;
    onLastRelease();
  }
}

/// Exposes a [PageScope] to descendants of a [ProviderContainer].
class PageScopeProvider extends InheritedWidget {
  const new({super.key, required this.scope, required super.child});

  final PageScope scope;

  static PageScope? maybeOf(BuildContext context) {
    return context.getInheritedWidgetOfExactType<PageScopeProvider>()?.scope;
  }

  static PageScope of(BuildContext context) {
    final scope = maybeOf(context);
    if (scope == null) {
      throw FlutterError(
        'PageScope.of() called with a context that does not contain a '
        'ProviderContainer.',
      );
    }
    return scope;
  }

  @override
  bool updateShouldNotify(covariant PageScopeProvider oldWidget) {
    return scope != oldWidget.scope;
  }
}

/// Context access to the [PageScope] owned by the nearest [ProviderContainer].
extension PageScopeContextExt on BuildContext {
  PageScope? get maybePageScope => PageScope.maybeOf(this);

  PageScope get pageScope => PageScope.of(this);

  T readPage<T extends Object>(
    PageInstanceCreator<T> creator, {
    Object? group,
    bool autoGroup = true,
  }) {
    return creator.read(
      pageScope,
      group: _resolveGroup(this, group, autoGroup),
    );
  }

  T readPageParams<T extends Object, P extends Object>(
    PageInstanceCreatorParams<T, P> creator,
    P params, {
    Object? group,
    bool autoGroup = true,
  }) {
    return creator.read(
      pageScope,
      params,
      group: _resolveGroup(this, group, autoGroup),
    );
  }
}

Object? _resolveGroup(
  BuildContext context,
  Object? group,
  bool autoGroup,
) {
  if (group != null) return group;
  if (!autoGroup) return null;
  return RouteQueueEntry.getGroup(context);
}

Object? _resolveScopeGroup(PageScope scope, Object? group, bool autoGroup) {
  if (group != null) return group;
  if (!autoGroup) return null;
  return scope.groupId;
}

/// Creates and caches one non-parameterized object.
///
/// A normal creator keeps its cache in the given [PageScope], so each page gets
/// its own instance. [PageInstanceCreator.shared] shares one instance across
/// every [PageScope] that reads it: each scope holds a lease, and the instance
/// is disposed once the last reading page scope is disposed.
final class PageInstanceCreator<T extends Object> {
  PageInstanceCreator(this._create) : _shared = false;
  PageInstanceCreator.shared(this._create) : _shared = true;

  final T Function() _create;
  final bool _shared;
  final _sharedValues = <Object?, _SharedEntry>{};

  bool get isShared => _shared;

  T watch(
    BuildContext context, {
    Object? group,
    bool autoGroup = true,
  }) {
    return read(
      PageScope.of(context),
      group: _resolveGroup(context, group, autoGroup),
    );
  }

  T watchProvider(
    ProviderBase owner, {
    Object? group,
    bool autoGroup = true,
  }) {
    final scope = owner._pageScope;
    if (scope == null) {
      throw StateError(
        'PageInstanceCreator.watchProvider() requires an owner created by '
        'a PageScope.',
      );
    }
    return read(scope, group: _resolveScopeGroup(scope, group, autoGroup));
  }

  T read(PageScope scope, {Object? group}) {
    if (!_shared) return scope.read(this, group, _create);
    scope._ensureActive();
    if (_sharedValues[group] case final existing?) {
      scope._retainShared(existing);
      return existing.value as T;
    }
    final host = PageScope(debugLabel: 'shared', groupId: group);
    final T instance;
    try {
      instance = host.read(this, group, _create);
    } catch (_) {
      host.dispose();
      rethrow;
    }
    late final _SharedEntry entry;
    entry = _SharedEntry(instance, () {
      if (identical(_sharedValues[group], entry)) {
        _sharedValues.remove(group);
      }
      host.dispose();
    });
    _sharedValues[group] = entry;
    scope._retainShared(entry);
    return instance;
  }

  T? value(PageScope scope, {Object? group}) {
    if (!_shared) return scope.value<T>(this, group);
    scope._ensureActive();
    return _sharedValues[group]?.value as T?;
  }
}

/// Creates and caches one parameterized object.
///
/// [PageInstanceCreatorParams.shared] shares one object per key across every
/// [PageScope] that reads it, releasing it when the last reading page scope is
/// disposed.
final class PageInstanceCreatorParams<T extends Object, P extends Object> {
  PageInstanceCreatorParams(this._create) : _shared = false;
  PageInstanceCreatorParams.shared(this._create) : _shared = true;

  final T Function(P params) _create;
  final bool _shared;
  final _sharedValues = <(Object? group, P params), _SharedEntry>{};

  bool get isShared => _shared;

  T watch(
    BuildContext context,
    P params, {
    Object? group,
    bool autoGroup = true,
  }) {
    return read(
      PageScope.of(context),
      params,
      group: _resolveGroup(context, group, autoGroup),
    );
  }

  T watchProvider(
    ProviderBase owner,
    P params, {
    Object? group,
    bool autoGroup = true,
  }) {
    final scope = owner._pageScope;
    if (scope == null) {
      throw StateError(
        'PageInstanceCreatorParams.watchProvider() requires an owner created '
        'by a PageScope.',
      );
    }
    return read(
      scope,
      params,
      group: _resolveScopeGroup(scope, group, autoGroup),
    );
  }

  T read(PageScope scope, P params, {Object? group}) {
    final cacheKey = (group, params);
    if (!_shared) return scope.read(this, cacheKey, () => _create(params));
    scope._ensureActive();
    if (_sharedValues[cacheKey] case final existing?) {
      scope._retainShared(existing);
      return existing.value as T;
    }
    final host = PageScope(debugLabel: 'shared', groupId: group);
    final T instance;
    try {
      instance = host.read(this, cacheKey, () => _create(params));
    } catch (_) {
      host.dispose();
      rethrow;
    }
    late final _SharedEntry entry;
    entry = _SharedEntry(instance, () {
      if (identical(_sharedValues[cacheKey], entry)) {
        _sharedValues.remove(cacheKey);
      }
      host.dispose();
    });
    _sharedValues[cacheKey] = entry;
    scope._retainShared(entry);
    return instance;
  }

  T? value(PageScope scope, P params, {Object? group}) {
    final cacheKey = (group, params);
    if (!_shared) return scope.value<T>(this, cacheKey);
    scope._ensureActive();
    return _sharedValues[cacheKey]?.value as T?;
  }
}
