part of 'notifier_scope.dart';

/// Anything that can be attached to a [ProviderContainerManager].
///
/// Owners (the [ProviderRef] of a `.ns` element, a [ProviderBase]) and nested
/// [ProviderContainerManager]s register themselves here so an invalidate can
/// reach them, and leave again when they close.
mixin ProviderContainerMixin {
  ProviderContainerManager? _manager;

  static ProviderContainerManager of(Object? obj) {
    if (obj is! BuildContext) {
      return .global;
    }
    return ProviderContainerManager.of(obj) ?? ProviderContainerManager.global;
  }

  void invalidateAll();

  /// Registers this to [manager]. Idempotent, and skipped for weak refs because
  /// a weak reader has no lifetime to clean up.
  void attachManager(ProviderContainerManager manager) {
    if (identical(manager, this)) return;
    if (_manager != null) return;
    manager._addContainer(this);
    _manager = manager;
  }

  void detachManager() {
    _manager?._removeContainer(this);
    _manager = null;
  }
}

/// A container that fans an invalidate out to every ref registered to it.
///
/// [global] is the root every [ProviderContainer] hangs off; each widget
/// subtree gets its own instance so a rebuild stays scoped.
final class ProviderContainerManager
    with ProviderContainerMixin, ContextManager {
  new({this.debugLabel});
  @override
  final String? debugLabel;
  static final global = ProviderContainerManager();
  bool get hasContainers => _containers.isNotEmpty;

  /// Everything registered to this manager. It only holds their identity: each
  /// one leaves on its own, through [detachManager] or `dispose`.
  final _containers = <ProviderContainerMixin>{};

  void _addContainer(ProviderContainerMixin container) {
    if (identical(container, this)) return;
    _containers.add(container);
  }

  void _removeContainer(ProviderContainerMixin container) {
    if (identical(container, this)) return;
    _containers.remove(container);
  }

  var _invalidating = false;

  /// Fans [ProviderRef.invalidateAll] out to every ref registered to this
  /// manager, nested containers included: each of them rebuilds its own element.
  @override
  void invalidateAll() {
    if (_invalidating) return;
    _invalidating = true;
    try {
      final containers = List.of(_containers);

      for (var container in containers) {
        container.invalidateAll();
      }
    } catch (e, s) {
      Log.e('$e\n$s');
    }
    _invalidating = false;
  }

  /// A nested manager (a [ProviderContainer] subtree) leaves its parent first,
  /// then disposes like [Ref.dispose].
  var _disposed = false;
  void dispose() {
    _disposed = true;
    detachManager();
    clearContext();
  }

  @override
  bool get isClosed => _disposed;

  /// The manager exposed by the nearest enclosing [ProviderContainer].
  static ProviderContainerManager? of(BuildContext? context) {
    return context
        ?.getInheritedWidgetOfExactType<_ProviderContainerScope>()
        ?.container;
  }
}

/// Creates a [ProviderContainerManager] for its subtree and registers it to
/// [ProviderContainerManager.global], so a global invalidate still reaches it.
class ProviderContainer extends StatefulWidget {
  const new({super.key, required this.child, this.debugLabel});
  final Widget child;
  final String? debugLabel;
  @override
  State<ProviderContainer> createState() => _ProviderContainerState();
}

class _ProviderContainerState extends State<ProviderContainer> {
  late final container = ProviderContainerManager(
    debugLabel: widget.debugLabel,
  );

  @override
  void initState() {
    container.attachManager(ProviderContainerMixin.of(context));
    super.initState();
  }

  @override
  void dispose() {
    container.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _ProviderContainerScope(container: container, child: widget.child);
  }
}

/// Exposes the subtree's manager, see [ProviderContainerManager.of].
class _ProviderContainerScope extends InheritedWidget {
  const new({required super.child, required this.container});
  final ProviderContainerManager container;
  @override
  bool updateShouldNotify(covariant _ProviderContainerScope oldWidget) {
    return container != oldWidget.container;
  }
}

final class AttachKey {
  new(this.key);
  final int key;

  @override
  int get hashCode => key;

  @override
  bool operator ==(Object other) {
    if (other is! AttachKey) return false;
    return key == other.key;
  }
}

/// One row of a manager's registry: the [AttachRef] it owns for an owner, the
/// key it is filed under, and an optional label for logging.
final class AttachEntry {
  new(this.ref, this.key);

  final AttachRef ref;
  final AttachKey key;
  Object? info;

  WeakReference<Object> get owner => ref.owner;

  bool get mounted {
    return ref.mounted;
  }

  void markNeedsBuild() {
    ref.invalidate();
  }

  void dispose() {
    ref.dispose();
  }
}

// mixin Listenable {
//   void onChanged();
// }

mixin ContextManager {
  String? get debugLabel;

  final _entries = <AttachKey, AttachEntry>{};

  late final _finalizer = Finalizer(_removeIfGone);

  /// The owner is gone: its strong ref is released here, which is what unpins
  /// the providers it read.
  void _removeIfGone(AttachKey key) {
    _entries.remove(key)?.dispose();
  }

  /// `true` once this manager stopped accepting attachments.
  bool get isClosed;

  AttachEntry create(AttachKey key, Object owner) {
    return .new(AttachRef(owner), key);
  }

  /// The strong ref this manager owns for one owner: it pins whatever that owner
  /// read, rebuilds it on a change, and is disposed when the owner goes.
  ///
  /// An owner that cannot be weakly referenced (a `String`, a number, a record)
  /// has no identity to keep an entry by, so it only gets a weak read.
  Ref attach(Object owner, Object debugInfo) {
    if (!_InstanceSlotMixin._weakable(owner)) {
      return .weakRef();
    }

    if (owner is Ref) {
      return owner;
    }

    final key = AttachKey(identityHashCode(owner));

    final v = _entries.putIfAbsent(key, () {
      _finalizer.attach(owner, key, detach: key);

      final value = create(key, owner);
      if (noplogEnabled) {
        value.info ??= debugInfo;
      }
      return value;
    });

    return v.ref;
  }

  void update() {
    // Snapshot the keys: dropping a dead entry below mutates the map, and a
    // listener may attach (`putIfAbsent`) or drop an owner while the walk is
    // still running. Both would invalidate a live iterator.
    for (final key in _entries.keys.toList()) {
      final value = _entries[key];
      if (value == null) continue;

      final entry = value;
      if (!entry.mounted) {
        final dead = _entries.remove(key);
        _finalizer.detach(key);
        dead?.dispose();
        continue;
      }

      entry.markNeedsBuild();
    }
  }

  void clearContext() {
    final values = _entries.values.toList();
    assert(() {
      if (!noplogEnabled) return true;
      for (var item in _entries.values) {
        nopLog.w('unmount: $debugLabel ${item.info}');
      }
      return true;
    }());

    _entries.clear();
    for (var value in values) {
      value.ref.dispose();
      _finalizer.detach(value.key);
    }
  }
}
