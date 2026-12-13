part of 'notifier_scope.dart';

/// Anything that can be attached to a [ProviderContainerManager].
///
/// Owners (the [ProviderRef] of a `.ns` element, a [RouteNode]) and nested
/// [ProviderContainerManager]s register themselves here so an invalidate can
/// reach them, and leave again when they close.
mixin ProviderContainerMixin {
  ProviderContainerManager? _manager;

  static ProviderContainerManager of(BuildContext? context) {
    return ProviderContainerManager.of(context) ??
        NRouter.getContainer(context) ??
        ProviderContainerManager.global;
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

  /// A nested manager (a [ProviderContainer] subtree, a [RouteNode]) leaves its
  /// parent first, then disposes like [Ref.dispose].
  var _disposed = false;
  void dispose() {
    _disposed = true;
    detachManager();
    clearContext();
  }

  @override
  bool get isWeakRef => _disposed;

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
  const new({super.key, required this.child});
  final Widget child;
  @override
  State<ProviderContainer> createState() => _ProviderContainerState();
}

class _ProviderContainerState extends State<ProviderContainer> {
  late final container = ProviderContainerManager();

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

final class ElementKey {
  new(this.key);
  final int key;

  @override
  int get hashCode => key;

  @override
  bool operator ==(Object other) {
    if (other is! ElementKey) return false;
    return key == other.key;
  }
}

final class ElementValue {
  new(this.element, this.ref);
  final WeakReference<Element> element;
  final Ref ref;
  Object? info;
}

mixin ContextManager {
  final _weakRefs = <ElementKey, ElementValue>{};

  late final _finalizer = Finalizer(_removeIfUnmounted);

  void _removeIfUnmounted(ElementKey key) {
    _weakRefs.remove(key);
  }

  bool get isWeakRef;

  ElementValue create(Element element) {
    final weak = WeakReference(element);
    return .new(weak, ElementRef(weak));
  }

  /// One element, one weak ref that can rebuild it: a plain [Ref] never reaches
  /// the element, so a provider recreate would leave the widget stale.
  Ref attach(BuildContext context, Object debugObj) {
    if (!context.mounted) return .weakRef();

    if (context is! Element) {
      Log.e('error: $context must a Element.');
      return .weakRef();
    }

    final key = ElementKey(identityHashCode(context));

    final v = _weakRefs.putIfAbsent(key, () {
      _finalizer.attach(context, key, detach: key);

      final value = create(context);
      if (noplogEnabled) {
        ModalRoute? page;
        if (WidgetsBinding.instance.schedulerPhase != .persistentCallbacks) {
          page = ModalRoute.of(context);
        }
        final info = "${page?.settings.name} ${key.key} $debugObj";
        value
          ..info = info
          ..ref.debugInfo ??= info;
      }
      return value;
    });

    return v.ref;
  }

  void update() {
    // Snapshot the keys: dropping a dead entry below mutates the map, and a
    // listener may attach (`putIfAbsent`) or drop an element while the walk is
    // still running. Both would invalidate a live iterator.
    for (final key in _weakRefs.keys.toList()) {
      final value = _weakRefs[key];
      if (value == null) continue;

      final element = value.element.target;
      if (element == null || !element.mounted) {
        _weakRefs.remove(key);
        _finalizer.detach(key);
        continue;
      }

      element.markNeedsBuild();
    }
  }

  void clearContext() {
    final keys = _weakRefs.keys.toList();
    assert(() {
      if (!noplogEnabled) return true;
      for (var item in _weakRefs.values) {
        nopLog.w('clear: ${item.info}');
      }
      return true;
    }());

    _weakRefs.clear();
    for (var key in keys) {
      _finalizer.detach(key);
    }
  }
}
