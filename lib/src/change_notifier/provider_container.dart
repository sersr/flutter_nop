part of 'notifier_scope.dart';

/// A page-level lifetime scope for providers.
///
/// Providers read through a [BuildContext] below this widget are attached to
/// its [ContainerManager], which keeps them alive and disposes them once no
/// container references them any more. [NotifyScopeElementMixin] owns a
/// manager of its own, so a `.ns` element forms a lifetime scope as well.
/// Reads through a [Ref] or a [ProviderBase] stay internal dependency edges and
/// do not register another manager.
class ProviderContainer extends StatefulWidget {
  const new({super.key, required this.child});
  final Widget child;

  static ContainerManager? maybeOf(BuildContext context) {
    if (context is NotifyScopeElementMixin) return context.manager;
    return context
        .getInheritedWidgetOfExactType<ProviderContainerScope>()
        ?.manager;
  }

  static ContainerManager of(BuildContext context) {
    final manager = maybeOf(context);
    if (manager == null) {
      throw FlutterError(
        'ProviderContainer.of() called with a context that does not contain '
        'a ProviderContainer.',
      );
    }
    return manager;
  }

  @override
  State<ProviderContainer> createState() => _ProviderContainerState();
}

class _ProviderContainerState extends State<ProviderContainer> {
  final _manager = ContainerManager();

  @override
  void dispose() {
    _manager.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ProviderContainerScope(manager: _manager, child: widget.child);
  }
}

class ProviderContainerScope extends InheritedWidget {
  const new({super.key, required this.manager, required super.child});
  final ContainerManager manager;

  @override
  bool updateShouldNotify(covariant ProviderContainerScope oldWidget) {
    return manager != oldWidget.manager;
  }
}

/// One side of a container reference: an object managed by one or more
/// [ContainerManagerMixin]s.
///
/// The object records which managers own it and closes only when the last
/// external manager is gone. `_owners` is the second level: provider slots
/// owned through `CreatorMixin.watchProvider(this)`. They do not count as container
/// references and are synced to this object's container managers.
mixin ContainerManagedMixin {
  final _managers = <ContainerManagerMixin>{};
  final _owners = <ContainerManagedMixin>{};
  var _closedByContainer = false;

  /// Whether at least one external container manager currently owns this object.
  bool get hasManagers => _managers.isNotEmpty;

  void attachManager(ContainerManagerMixin manager) {
    if (_closedByContainer || manager.isDisposed) return;
    if (!_managers.add(manager)) return;
    manager._instances.add(this);
    _syncOwnedToManagers();
    onManagerAttached(manager);
  }

  void attachOwned(ContainerManagedMixin owned) {
    if (_closedByContainer) return;
    _owners.add(owned);
    for (final manager in List.of(_managers)) {
      owned.attachManager(manager);
    }
  }

  void detachOwned(ContainerManagedMixin owned) {
    _owners.remove(owned);
  }

  /// Every second-level owner is contained in this object's managers.
  void _syncOwnedToManagers() {
    if (_owners.isEmpty || _managers.isEmpty) return;
    for (final owned in _owners) {
      for (final manager in _managers) {
        owned.attachManager(manager);
      }
    }
  }

  /// Called after [manager] was actually added; slots use it to cancel the
  /// legacy close schedule and attach the same manager to their dependencies.
  void onManagerAttached(ContainerManagerMixin manager) {}

  void detachManager(ContainerManagerMixin manager) {
    if (!_managers.remove(manager)) return;
    manager._instances.remove(this);
    if (_owners.isNotEmpty && _managers.isNotEmpty) _syncOwnedToManagers();
    _checkManagers();
  }

  /// A container is going away: remove it from this instance and report
  /// whether this instance now has no managers left. Synchronization only runs
  /// when an owner and a remaining manager both exist.
  bool _removeManager(ContainerManagerMixin manager) {
    if (!_managers.remove(manager)) return false;
    if (_owners.isNotEmpty && _managers.isNotEmpty) _syncOwnedToManagers();
    return _managers.isEmpty;
  }

  void _checkManagers() {
    if (_closedByContainer || _managers.isNotEmpty) return;
    _closedByContainer = true;
    onLastManagerRemoved();
  }

  /// The owned object reached zero container references.
  void onLastManagerRemoved();

  /// Drops every back-reference when the object itself closes, so a disposed
  /// object is never kept in a manager's set.
  void releaseManagers() {
    _closedByContainer = true;
    if (_managers.isNotEmpty) {
      for (final manager in List.of(_managers)) {
        manager._instances.remove(this);
      }
      _managers.clear();
    }
    _owners.clear();
  }
}

/// The container side: holds strong references to every managed object it
/// reaches. [dispose] tells each object this container is gone; objects with
/// no remaining manager close themselves.
mixin class ContainerManagerMixin {
  final _instances = <ContainerManagedMixin>{};
  var _disposed = false;

  bool get isDisposed => _disposed;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final instances = List.of(_instances);
    _instances.clear();
    List<ContainerManagedMixin>? pending;
    for (final instance in instances) {
      if (instance._removeManager(this)) {
        (pending ??= <ContainerManagedMixin>[]).add(instance);
      }
    }
    if (pending != null) {
      for (final instance in pending) {
        instance._checkManagers();
      }
    }
  }
}

final class ContainerManager extends ContainerManagerMixin {}
