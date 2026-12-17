part of 'notifier_scope.dart';

/// A parameterized, multi-instance form of [NotifierRef].
///
/// Each `(group, key ?? params)` builds one independent [NotifierRef] node.
/// Watching a key subscribes to that node and triggers recomputation when its
/// upstream dependencies change. A node is disposed and removed at the end of
/// the turn once its last dependent detaches; deferring by one microtask keeps
/// a rebuild's detach-then-reattach from replacing a live node. It keeps only
/// node values; `ProviderBase` lifecycle and page-scope ownership belong to
/// [PageInstanceCreator].
final class MultiNotifierRef<T, P extends Object> {
  MultiNotifierRef(this._builder);

  final T Function(RefParams<P> ref) _builder;
  final _nodes = <(Object?, Object?), _MultiNode<T, P>>{};
  final _pendingReleases = <(Object?, Object?)>{};

  int get length => _nodes.length;

  bool get isEmpty => _nodes.isEmpty;

  bool contains(P params, {Object? group, Object? key}) {
    return _nodes.containsKey((group, key ?? params));
  }

  T watch(BuildContext context, P params, {Object? group, Object? key}) {
    final node = _nodeFor(params, group, key);
    if (context is NotifyScopeElementMixin) {
      return node.watchRef(context.ownRef);
    }
    return node.watch(context);
  }

  T watchRef(Ref ref, P params, {Object? group, Object? key}) {
    return _nodeFor(params, group, key).watchRef(ref);
  }

  /// Peeks at an existing key's value without creating a node.
  T? value(P params, {Object? group, Object? key}) {
    return _nodes[(group, key ?? params)]?.value;
  }

  void refresh(P params, {Object? group, Object? key}) {
    _nodes[(group, key ?? params)]?.refresh();
  }

  /// Disposes and removes one keyed node.
  bool disposeKey(P params, {Object? group, Object? key}) {
    final cacheKey = (group, key ?? params);
    _pendingReleases.remove(cacheKey);
    final node = _nodes.remove(cacheKey);
    if (node == null) return false;
    node.dispose();
    return true;
  }

  /// Disposes and removes every keyed node.
  void dispose() {
    final nodes = _nodes.values.toList().reversed;
    _nodes.clear();
    _pendingReleases.clear();
    for (final node in nodes) {
      node.dispose();
    }
  }

  void _release((Object?, Object?) cacheKey, _MultiNode<T, P> node) {
    if (!identical(_nodes[cacheKey], node)) return;
    if (!_pendingReleases.add(cacheKey)) return;
    scheduleMicrotask(() {
      _pendingReleases.remove(cacheKey);
      final current = _nodes[cacheKey];
      if (current == null || !identical(current, node) || node.hasDependents) {
        return;
      }
      _nodes.remove(cacheKey);
      node.dispose();
    });
  }

  _MultiNode<T, P> _nodeFor(P params, Object? group, Object? key) {
    final cacheKey = (group, key ?? params);
    final existing = _nodes[cacheKey];
    if (existing != null) return existing;
    final node = _MultiNode<T, P>(
      (ref) => _builder(ref as RefParams<P>),
      params,
      (node) => _release(cacheKey, node),
    );
    _nodes[cacheKey] = node;
    return node;
  }
}

final class _MultiNode<T, P extends Object> extends NotifierRef<T> {
  _MultiNode(super.builder, this.params, this._onEmpty);

  final P params;
  final void Function(_MultiNode<T, P> node) _onEmpty;

  @override
  RefParams<P> createChildRef() {
    return RefParams(onChanged: handleInvalidated, params: params);
  }

  @override
  void onDependentsChanged() {
    if (hasNoDependents) _onEmpty(this);
  }
}

/// A parameterized, multi-instance form of [NotifierRefAsync].
///
/// Each `(group, key ?? params)` builds one independent [NotifierRefAsync]
/// node. [watch] returns the cached value and registers the reader edge;
/// [valueAsync] returns the future of the fresh value. Nodes are released by
/// the same last-dependent rule as [MultiNotifierRef].
final class MultiNotifierRefAsync<T, P extends Object> {
  MultiNotifierRefAsync(
    this._builder, {
    this.retryDuration = const Duration(seconds: 5),
  });

  final Future<T> Function(RefParams<P> ref) _builder;
  final Duration retryDuration;
  final _nodes = <(Object?, Object?), _MultiAsyncNode<T, P>>{};
  final _pendingReleases = <(Object?, Object?)>{};

  int get length => _nodes.length;

  bool get isEmpty => _nodes.isEmpty;

  bool contains(P params, {Object? group, Object? key}) {
    return _nodes.containsKey((group, key ?? params));
  }

  /// Registers [context] as a reader and returns the cached value.
  T? watch(BuildContext context, P params, {Object? group, Object? key}) {
    final node = _nodeFor(params, group, key);
    if (context is NotifyScopeElementMixin) {
      return node.watchRef(context.ownRef);
    }
    return node.watch(context);
  }

  /// Registers [ref] as a reader and returns the cached value.
  T? watchRef(Ref ref, P params, {Object? group, Object? key}) {
    return _nodeFor(params, group, key).watchRef(ref);
  }

  /// Peeks at an existing key's cached value without creating a node.
  T? value(P params, {Object? group, Object? key}) {
    return _nodes[(group, key ?? params)]?.value;
  }

  /// Returns the fresh value, creating the node if needed.
  Future<T> valueAsync(P params, {Object? group, Object? key}) {
    return _nodeFor(params, group, key).valueAsync;
  }

  void refresh(P params, {Object? group, Object? key}) {
    _nodes[(group, key ?? params)]?.refresh();
  }

  /// Disposes and removes one keyed node.
  bool disposeKey(P params, {Object? group, Object? key}) {
    final cacheKey = (group, key ?? params);
    _pendingReleases.remove(cacheKey);
    final node = _nodes.remove(cacheKey);
    if (node == null) return false;
    node.dispose();
    return true;
  }

  /// Disposes and removes every keyed node.
  void dispose() {
    final nodes = _nodes.values.toList().reversed;
    _nodes.clear();
    _pendingReleases.clear();
    for (final node in nodes) {
      node.dispose();
    }
  }

  void _release((Object?, Object?) cacheKey, _MultiAsyncNode<T, P> node) {
    if (!identical(_nodes[cacheKey], node)) return;
    if (!_pendingReleases.add(cacheKey)) return;
    scheduleMicrotask(() {
      _pendingReleases.remove(cacheKey);
      final current = _nodes[cacheKey];
      if (current == null || !identical(current, node) || node.hasDependents) {
        return;
      }
      _nodes.remove(cacheKey);
      node.dispose();
    });
  }

  _MultiAsyncNode<T, P> _nodeFor(P params, Object? group, Object? key) {
    final cacheKey = (group, key ?? params);
    final existing = _nodes[cacheKey];
    if (existing != null) return existing;
    final node = _MultiAsyncNode<T, P>(
      (ref) => _builder(ref as RefParams<P>),
      params,
      (node) => _release(cacheKey, node),
      retryDuration: retryDuration,
    );
    _nodes[cacheKey] = node;
    return node;
  }
}

final class _MultiAsyncNode<T, P extends Object> extends NotifierRefAsync<T> {
  _MultiAsyncNode(
    super.builder,
    this.params,
    this._onEmpty, {
    super.retryDuration,
  });

  final P params;
  final void Function(_MultiAsyncNode<T, P> node) _onEmpty;

  @override
  RefParams<P> createChildRef() {
    return RefParams(onChanged: handleInvalidated, params: params);
  }

  @override
  void onDependentsChanged() {
    if (hasNoDependents) _onEmpty(this);
  }
}
