part of 'notifier_scope.dart';

/// The handle a provider keeps for one thing that reads it.
///
/// When a provider is read, `ProviderInstance._mount` stores this handle in its
/// `_strongRefs` / `_weakRefs`, and later pushes changes back through
/// [markDirty]. [WeakRef] registers itself as a weak dependent and is never
/// notified; [StrongRef] is the live one that keeps a local list and forwards
/// changes. Build one with [Ref.weakRef] or [Ref.strongRef] — the class itself
/// is not instantiable.
abstract class Ref {
  new({this.debugLabel, required this.alwaysWeakRef});
  factory strongRef({void Function()? onChanged, String? debugLabel}) =
      StrongRef.new;
  factory weakRef({String? debugLabel}) = WeakRef.new;

  final String? debugLabel;

  /// `true` when this handle must never keep a provider alive.
  ///
  /// Monotonic: it becomes `true` by construction ([alwaysWeakRef]) or through
  /// [dispose], and never goes back to `false`.
  bool get isWeakRef => alwaysWeakRef || _disposed;

  /// Weak from the start, see [WeakRef].
  final bool alwaysWeakRef;

  var _disposed = false;

  /// Turns a strong handle into a weak one, dropping the edges it already holds.
  ///
  /// Irreversible, and a no-op on a handle that is already demoted. Detaching
  /// matters: [isWeakRef] only affects *future* reads, so a demoted ref left in
  /// a provider's `_strongRefs` would be pinned by that set forever and the
  /// provider could never fall back to a weak holder.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _detachProviders();
  }

  /// Identity key used as the map key of weak dependents, so a provider can
  /// track this handle without holding it strongly.
  final _cacheKey = Object();

  /// Called by a provider when it is about to recreate itself, so whoever reads
  /// it can rebuild in turn.
  ///
  /// Only strong handles receive it: `addDependent` routes weak ones to
  /// `_weakRefs`, and only `_strongRefs` are notified.
  void markDirty();

  /// Providers this ref reads; mirrored in each provider's dependents.
  ///
  /// A weak handle keeps this list too, so [refresh] works from either kind.
  /// What makes it weak is only how the *provider* stores it.
  final _providers = <ProviderMixin>{};

  bool get hasProviders => _providers.isNotEmpty;

  /// Registers [provider] as something this ref reads.
  void _dependOn(ProviderMixin provider) {
    if (_disposed) {
      // A demoted handle has no lifetime left to walk the graph with: it shows
      // up as a weak dependent on the provider side and nothing else.
      provider.addDependent(this);
      return;
    }
    if (_providers.add(provider)) {
      provider.addDependent(this);
    }
  }

  /// Drops every dependency edge but keeps the ref open.
  ///
  /// Used before a recreate and before a refresh: the providers stay alive and
  /// are read again while rebuilding, so the edges are rebuilt from scratch.
  void _detachProviders() {
    if (_providers.isEmpty) return;

    final providers = List.of(_providers);
    _providers.clear();
    for (var item in providers) {
      item.removeDependent(this);
    }
  }

  var _refreshing = false;

  /// Refreshes everything this ref reads, then marks itself dirty so the next
  /// read rebuilds. Guarded against re-entry, since a provider hook may refresh
  /// its ref again.
  void refresh() {
    if (_refreshing) return;
    if (_disposed) return;
    if (_providers.isEmpty) return;
    try {
      _refreshing = true;
      final providers = List.of(_providers);
      for (var item in providers) {
        item.handleRefresh();
      }
    } catch (e, s) {
      Log.e('$e\n$s');
    }
    _refreshing = false;
    markDirty();
  }
}

/// A [Ref] that is weak by construction.
///
/// Use it for readers with no lifetime to speak of (one-shot lookups): it shows
/// up in `_weakRefs` only as a `WeakReference`, so it never keeps a
/// provider alive, and the provider turns itself into a weak holder once no
/// strong dependent is left.
///
/// It keeps the same `_providers` list a [StrongRef] does, so [refresh] works:
/// it reaches every provider this handle read, then lands in a no-op
/// [markDirty] — a weak reader has no local rebuild to trigger.
final class WeakRef extends Ref {
  new({super.debugLabel}) : super(alwaysWeakRef: true);

  /// Unreachable from the framework: a weak handle never enters `_strongRefs`,
  /// so no provider ever asks it to rebuild.
  @override
  void markDirty() {}

  static T run<T>(T Function(Ref ref) task) {
    final ref = WeakRef();
    var isFuture = false;
    try {
      final res = task(ref);
      if (res is Future) {
        isFuture = true;
        res.whenComplete(ref.dispose);
      }
      return res;
    } finally {
      if (!isFuture) ref.dispose();
    }
  }
}

/// A [Ref] that has a lifetime: it holds what it reads and reacts to changes.
///
/// Every dependency edge is stored twice, once here in [_providers] and once in
/// the provider's dependents, so both sides can walk it. On a change the
/// provider calls [markDirty]; on a close or a recreate this ref calls
/// `removeDependent` so the provider learns it is no longer read.
///
/// It is strong from construction; it turns weak through [dispose], which is
/// also what [_close] does — the owner path only adds a double-close assert.
final class StrongRef extends Ref {
  new({this.onChanged, super.debugLabel}) : super(alwaysWeakRef: false);

  /// Reported when one of `_providers` changes. `null` means nobody wants the
  /// notification and only the dirty flag is kept up to date.
  final void Function()? onChanged;

  /// Owner-side close: the same end state as [dispose] — no edges left, weak
  /// from now on — except that closing twice is a bug and asserts instead of
  /// returning quietly.
  void _close() {
    assert(!_disposed, 'StrongRef closed twice');
    dispose();
  }

  /// Forwards a change to [onChanged]. Exceptions are logged instead of
  /// rethrown, so one broken listener cannot break the propagation loop.
  @override
  void markDirty() {
    if (_disposed || onChanged == null) return;
    try {
      onChanged?.call();
    } catch (e, s) {
      Log.e('$e\n$s');
    }
  }
}

final class ProviderRefParams<P> extends ProviderRef {
  new _inner({required super.onChanged, required this.params}) : super._inner();

  /// Typed parameters of this ref. `InstanceCreator` uses them as part of the
  /// cache key, so two refs with different [params] never share an instance.
  final P params;
}

/// A [StrongRef] that belongs to a container: it registers itself to one
/// [ProviderContainerManager], which lets a container refresh reach every ref
/// below it. [ProviderRefParams] adds the typed `params` used as a cache key.
final class ProviderRef extends StrongRef with ProviderContainerMixin {
  new _inner({required void Function() onChanged, super.debugLabel})
    : super(onChanged: onChanged);

  /// Binds this ref to the nearest container: the enclosing
  /// [ProviderContainer] scope, the router's global dependence, or
  /// [ProviderContainerManager.global].
  void _resolveManager(BuildContext? context) {
    if (_manager != null) return;
    if (isWeakRef) return;

    final manager =
        ProviderContainerManager._of(context) ??
        NRouter.maybeOf(context)?.globalDependence ??
        ProviderContainerManager.global;
    attachManager(manager);
  }

  /// Leaves the manager first, then closes like [StrongRef._close].
  @override
  void _close() {
    detachManager();
    super._close();
  }
}

/// Anything that can be attached to a [ProviderContainerManager].
///
/// Owners ([NotifyScope.provider], [ProviderStateMixin]) and nested containers
/// (a [ProviderContainer] subtree, a [RouteNode]) register themselves here so a
/// refresh can reach them, and leave again when they close.
mixin ProviderContainerMixin {
  ProviderContainerManager? _manager;

  bool get isWeakRef;
  void refresh();

  /// Registers this to [manager]. Idempotent, and skipped for weak refs because
  /// a weak reader has no lifetime to clean up.
  void attachManager(ProviderContainerManager manager) {
    if (identical(manager, this)) return;
    if (_manager != null) return;
    if (isWeakRef) return;
    manager._addContainer(this);
    _manager = manager;
  }

  void detachManager() {
    _manager?._removeContainer(this);
    _manager = null;
  }
}

/// A container that fans a refresh out to every ref registered to it.
///
/// [global] is the root every [ProviderContainer] hangs off; each widget
/// subtree gets its own instance so a rebuild stays scoped.
final class ProviderContainerManager extends StrongRef
    with ProviderContainerMixin {
  new({super.debugLabel});
  static final global = ProviderContainerManager();

  bool get hasContainers => _containers.isNotEmpty;

  /// Everything registered to this manager. It only holds their identity: each
  /// one leaves on its own, through [detachManager] or `_close`.
  final _containers = <ProviderContainerMixin>{};

  void _addContainer(ProviderContainerMixin container) {
    if (identical(container, this)) return;
    _containers.add(container);
  }

  void _removeContainer(ProviderContainerMixin container) {
    if (identical(container, this)) return;
    _containers.remove(container);
  }

  /// Refreshes every registered ref first, then its own providers through
  /// [StrongRef.refresh].
  @override
  void refresh() {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final containers = List.of(_containers);

      for (var container in containers) {
        container.refresh();
      }
    } catch (e, s) {
      Log.e('$e\n$s');
    }
    _refreshing = false;

    super.refresh();
  }

  /// A nested manager (a [ProviderContainer] subtree, a [RouteNode]) leaves its
  /// parent first, then closes like [StrongRef._close].
  @override
  void _close() {
    detachManager();
    super._close();
  }

  /// The manager exposed by the nearest enclosing [ProviderContainer].
  static ProviderContainerManager? _of(BuildContext? context) {
    return context
        ?.getInheritedWidgetOfExactType<_ProviderContainerScope>()
        ?.container;
  }
}

/// Creates a [ProviderContainerManager] for its subtree and registers it to
/// [ProviderContainerManager.global], so a global refresh still reaches it.
class ProviderContainer extends StatefulWidget {
  const new({super.key, required this.child});
  final Widget child;
  @override
  State<ProviderContainer> createState() => _ProviderContainerState();
}

class _ProviderContainerState extends State<ProviderContainer> {
  late final container = ProviderContainerManager();

  @override
  void initState() {
    ProviderContainerManager.global._addContainer(container);
    super.initState();
  }

  @override
  void dispose() {
    ProviderContainerManager.global._removeContainer(container);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _ProviderContainerScope(container: container, child: widget.child);
  }
}

/// Exposes the subtree's manager, see [ProviderContainerManager._of].
class _ProviderContainerScope extends InheritedWidget {
  const new({required super.child, required this.container});
  final ProviderContainerManager container;
  @override
  bool updateShouldNotify(covariant _ProviderContainerScope oldWidget) {
    return container != oldWidget.container;
  }
}
