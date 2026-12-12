part of 'notifier_scope.dart';

/// The handle a provider keeps for one thing that reads it.
///
/// When a provider is read, `ProviderInstance._mount` stores this handle as a
/// weak dependent, and later pushes changes back through [markDirty]. Every
/// ref is weak: it never pins a provider, it only lets the provider notify it
/// while it is alive. Build one with [Ref.weakRef] or [Ref.tempRef] — the class
/// itself is not instantiable.
abstract class Ref with ChangeNotifier, ContextManager {
  new({this.debugLabel, this.isTempRef = false});
  factory weakRef({String? debugLabel}) = WeakRef.new;
  factory providerRef({required VoidCallback onChanged, String? debugLabel}) =
      ProviderRef._inner;

  factory tempRef({String? debugLabel}) = TempRef.new;

  final String? debugLabel;

  Object? debugInfo;

  ProviderHandle<T> watch<T>(ProviderHandle<T> handle) {
    return .new(handle.provider);
  }

  @override
  ElementValue create(Element element) {
    return .new(.new(element), this);
  }

  /// Forwards a change to [onChanged]. Exceptions are logged instead of
  /// rethrown, so one broken listener cannot break the propagation loop.
  void markDirty() {
    if (_disposed) return;
    try {
      notifyListeners();
      update();
    } catch (e, s) {
      Log.e('$e\n$s');
    }
  }

  /// `true` when this handle is weak by construction or has been closed.
  ///
  /// Monotonic: it becomes `true` at construction ([WeakRef], [ElementRef]) or
  /// through [dispose], and never goes back to `false`.
  @override
  bool get isWeakRef => _disposed;

  /// Weak from the start, see [WeakRef].
  final bool isTempRef;

  var _disposed = false;

  /// Closes the handle and drops the edges it already holds.
  ///
  /// Irreversible, and a no-op on a handle that is already closed. Detaching
  /// matters: the provider must learn that this reader is gone so it can fall
  /// back to the normal weak path.
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _detachProviders();
    clearContext();
    super.dispose();
  }

  /// Identity key used as the map key of weak dependents, so a provider can
  /// track this handle without holding it strongly.
  final _cacheKey = Object();

  bool get hasProviders;

  /// Registers [provider] as something this ref reads.
  void dependOn(RefListenerMixin provider) {}

  /// Drops every dependency edge but keeps the ref open.
  ///
  /// Used before a recreate and before a refresh: the providers stay alive and
  /// are read again while rebuilding, so the edges are rebuilt from scratch.
  void _detachProviders() {}

  /// Refreshes everything this ref reads, then marks itself dirty so the next
  /// read rebuilds. Guarded against re-entry, since a provider hook may refresh
  /// its ref again.
  void refresh() {}
}

/// Refs that are reading right now, innermost last.
///
/// A scope is pushed for the duration of one synchronous callback — an element
/// build, a node recompute, or a provider factory — and popped when it returns.
/// `.value` inside that window subscribes to the scope, the way `hold(ref)`
/// would. Everything is a stack of plain objects on purpose: no zone, so an
/// exception or an early return cannot leave a reader behind as long as the
/// pusher pops in `finally`.
final _readers = <Ref>[];

/// The scope a `.value` read should subscribe to, `null` for a plain read.
Ref? get _currentReader => _readers.isEmpty ? null : _readers.last;

mixin RefListenerMixin {
  bool get isClosed;

  bool refIsValid(Ref ref);

  void mount(Ref ref) {
    if (isClosed) return;
    if (refIsValid(ref)) {
      ref.dependOn(this);
    }
  }

  /// Subscribes the scope reading right now, so a plain `.value` inside a
  /// build, a factory or a node recompute behaves like `hold(ref)`.
  ///
  /// Outside any scope ([_currentReader] is null) it does nothing: a top-level
  /// read stays inert.
  void _autoHold() {
    if (_currentReader case final ref?) mount(ref);
  }

  /// Refs that read this provider, keyed by [Ref._cacheKey] and held through a
  /// [WeakReference] so they can be collected. Entries are dropped by
  /// [_weakRefFinalizer] once the ref dies.
  final _weakRefs = <Object, WeakReference<Ref>>{};

  late final _weakRefFinalizer = Finalizer<Object>(removeWeakDependent);

  bool get hasDependents => _weakRefs.isNotEmpty;

  bool get hasNoDependents => _weakRefs.isEmpty;

  void addDependent(Ref ref) {
    if (_weakRefs.containsKey(ref._cacheKey)) {
      return;
    }
    _weakRefs[ref._cacheKey] = .new(ref);
    _weakRefFinalizer.attach(ref, ref._cacheKey, detach: ref._cacheKey);
    onDependentsChanged();
  }

  void removeDependent(Ref ref) {
    final v = _weakRefs.remove(ref._cacheKey);
    if (v != null) {
      _weakRefFinalizer.detach(ref._cacheKey);
      onDependentsChanged();
    }
  }

  void removeWeakDependent(Object key) {
    final v = _weakRefs.remove(key);
    if (v != null) {
      onDependentsChanged();
    }
  }

  void markNeedsRecreate() {
    // Nobody is registered: the cached object is stale and there is nobody to
    // tell. The holder drops it now instead of waiting for the dispose timer,
    // and the next read builds a fresh one — no dirty flag has to survive the
    // gap between the two.
    if (hasNoDependents) {
      onNoDependents();
      return;
    }

    // Rebuild now and compare with the object on the slot. A factory that reads
    // from a cache hands back the same object (or an equal one), and then
    // nothing downstream can observe a change: stop the cascade instead of
    // rebuilding every dependent.
    if (recreateUnchanged()) return;

    // Every reader subscribes. A reader is released on its own schedule
    // (collect, demote, dispose), so skipping it here would leave a live
    // element on a stale object.
    final refs = [
      for (var e in _weakRefs.values)
        if (e.target case final Ref ref) ref,
    ];
    for (var item in refs) {
      item.markDirty();
    }
  }

  /// Rebuilds once and reports whether the result is the same as the object
  /// that was on the slot. Only an instance holder can compare; everything else
  /// keeps notifying.
  bool recreateUnchanged() => false;

  void onDependentsChanged();

  /// A dependency changed while no reader is registered. The holder may drop
  /// the object right away; a factory that is still running owns the slot until
  /// it returns.
  void onNoDependents();

  /// A [TempRef] read: nothing is registered, but it still counts as a ref
  /// coming in, so the provider restarts its grace countdown.
  void onTempRead();

  void handleRefresh();
}

mixin RefProviderMixin on Ref {
  /// Providers this ref reads; mirrored in each provider's dependents.
  ///
  /// Every ref keeps this list, so [refresh] works from any kind.
  /// What makes it weak is only how the *provider* stores it.
  final _providers = <RefListenerMixin>{};

  @override
  bool get hasProviders => _providers.isNotEmpty;

  /// Registers [provider] as something this ref reads.
  @override
  void dependOn(RefListenerMixin provider) {
    if (_disposed) {
      // A disposed handle has no lifetime left to walk the graph with: it
      // shows up as a weak dependent on the provider side and nothing else.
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
  @override
  void _detachProviders() {
    if (_providers.isEmpty) return;

    final providers = List.of(_providers);
    _providers.clear();
    for (var item in providers) {
      item.removeDependent(this);
    }
  }

  var _refreshing = false;

  @override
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
/// reader is left.
///
/// It keeps the same `_providers` list every ref does, so [refresh] works:
/// it reaches every provider this handle read, then lands in a no-op
/// [markDirty] — a weak reader has no local rebuild to trigger.
final class WeakRef extends Ref with RefProviderMixin {
  new({super.debugLabel}) : super(isTempRef: false);

  @override
  bool get isWeakRef => true;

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

/// The ref a [ProviderContainerManager] hands out for one element.
///
/// Weak like [WeakRef] — it never pins a provider — but [markDirty] rebuilds
/// that element, which is what `creator.watch(context)` relies on.
final class ElementRef extends Ref with RefProviderMixin {
  new(this.element) : super(isTempRef: false);

  final WeakReference<Element> element;

  @override
  bool get isWeakRef => true;

  @override
  void markDirty() {
    if (_disposed) return;
    super.markDirty();
    final target = element.target;
    if (target != null && target.mounted) target.markNeedsBuild();
  }
}

/// A [Ref] that reads once and registers nothing.
///
/// It never becomes a dependent, so it can neither pin a provider nor promote a
/// weakly held object. It still counts as a read: the provider restarts its
/// grace countdown for it, so a provider kept alive only by `tempRef` reads is
/// released one `grace` after the last of them.
final class TempRef extends Ref {
  new({super.debugLabel}) : super(isTempRef: true);
  @override
  bool get hasProviders => false;

  @override
  void dependOn(RefListenerMixin provider) {
    provider.onTempRead();
  }
}

final class ProviderRefParams<P> extends ProviderRef {
  new _inner({required super.onChanged, required this.params}) : super._inner();

  /// Typed parameters of this ref. `InstanceCreatorParams` uses them as part
  /// of the cache key, so two refs with different [params] never share an
  /// instance.
  final P params;
}

/// A [Ref] that belongs to a container: it registers itself to one
/// [ProviderContainerManager], which lets a container refresh reach every ref
/// below it.
final class ProviderRef extends Ref
    with RefProviderMixin, ProviderContainerMixin {
  new _inner({required this.onChanged, super.debugLabel}) : super();

  final VoidCallback onChanged;

  /// Binds this ref to the nearest container: the enclosing
  /// [ProviderContainer] scope, the router's global dependence, or
  /// [ProviderContainerManager.global].
  void resolveManager(BuildContext? context) {
    if (_manager != null) return;
    if (isWeakRef) return;
    if (_disposed) return;

    attachManager(ProviderContainerMixin.of(context));
  }

  @override
  void markDirty() {
    if (_disposed) return;
    super.markDirty();
    try {
      onChanged();
    } catch (_) {}
  }

  void clearListeners() {
    final list = List.of(_providers);
    _providers.clear();
    for (var item in list) {
      item.removeDependent(this);
    }
  }

  /// Leaves the manager first, then closes like [Ref.dispose].
  @override
  void dispose() {
    detachManager();
    super.dispose();
  }
}

/// Anything that can be attached to a [ProviderContainerManager].
///
/// Owners ([NotifyScope.provider]) and nested containers
/// (a [ProviderContainer] subtree, a [RouteNode]) register themselves here so a
/// refresh can reach them, and leave again when they close.
mixin ProviderContainerMixin {
  ProviderContainerManager? _manager;

  static ProviderContainerManager of(BuildContext? context) {
    return ProviderContainerManager.of(context) ??
        NRouter.getContainer(context) ??
        ProviderContainerManager.global;
  }

  void refresh();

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

/// A container that fans a refresh out to every ref registered to it.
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

  var _refreshing = false;

  /// Refreshes every registered ref first, then its own providers through
  /// [RefProviderMixin.refresh].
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

  /// One element, one weak ref that can rebuild it. A plain [Ref] never
  /// reaches the element, so a provider recreate would leave the widget stale.

  /// The manager exposed by the nearest enclosing [ProviderContainer].
  static ProviderContainerManager? of(BuildContext? context) {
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
