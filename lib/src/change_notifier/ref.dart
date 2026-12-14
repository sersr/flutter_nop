part of 'notifier_scope.dart';

/// The handle a provider keeps for one thing that reads it.
///
/// When a provider is read, [RefListenableMixin.mount] stores this handle as a
/// weak dependent, and later pushes changes back through [invalidate]. Every
/// ref is weak: it never pins a provider, it only lets the provider notify it
/// while it is alive. Build one with [Ref.weakRef], [Ref.providerRef] or
/// [Ref.tempRef] — the class itself is not instantiable.
abstract class Ref with ChangeNotifier {
  new({this.debugLabel, this.isTempRef = false});
  factory weakRef({String? debugLabel}) = WeakRef.new;
  factory providerRef({required VoidCallback onChanged, String? debugLabel}) =
      ProviderRef._inner;

  factory tempRef({String? debugLabel}) = TempRef.new;


  final String? debugLabel;

  /// Returns a handle on the same provider that reads through this ref.
  ///
  /// The handle keeps its own lifetime: a `value` read mounts this ref on the
  /// provider, so a change upstream reaches whatever this ref rebuilds, and
  /// `dispose()` on the result closes this ref too. Only the provider closure is
  /// reused — [handle]'s `group` / `key` and its own ref are not carried over.
  // ProviderHandle<T> watch<T>(ProviderHandle<T> handle) {
  //   return .new(handle.provider, this);
  // }

  /// Marks this reader stale: notifies its own listeners and rebuilds the
  /// elements attached to it.
  ///
  /// [ProviderRef] additionally forwards the change to its `onChanged`.
  /// Exceptions are logged instead of rethrown, so one broken listener cannot
  /// break the propagation loop.
  void invalidate() {
    if (_disposed) return;
    try {
      notifyListeners();
    } catch (e, s) {
      Log.e('$e\n$s');
    }
  }

  /// `true` when this handle is weak by construction or has been closed.
  ///
  /// Monotonic: it becomes `true` at construction ([WeakRef], [ElementRef]) or
  /// through [dispose], and never goes back to `false`.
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
    super.dispose();
  }

  /// Identity key used as the map key of weak dependents, so a provider can
  /// track this handle without holding it strongly.
  final _cacheKey = Object();

  bool get hasProviders;

  /// Registers [provider] as something this ref reads.
  void dependOn(RefListenableMixin provider) {}

  /// Drops every dependency edge but keeps the ref open.
  ///
  /// Used before a recreate: the providers stay alive and are read again while
  /// rebuilding, so the edges are rebuilt from scratch.
  void _detachProviders() {}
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

/// Whether a plain `.value` read subscribes the scope that is reading it.
///
/// Global switch, on by default: `false` turns auto-read off for every node at
/// once, e.g. while bootstrapping or in a test. A read subscribes only when this
/// and the node's own [RefListenableMixin.autoHoldEnabled] are both `true`.
bool autoHoldEnabledGlobal = true;

/// Something a [Ref] can read and be notified by: the provider side of an edge.
///
/// Naming follows [Listenable]: a listener listens, a listenable is listened to.
/// This mixin is the latter — it keeps the refs reading it in [_weakRefs] and
/// walks them in [markNeedsRecreate], so it never pins a reader.
///
/// The ref side of the same edge is [RefProvidersMixin], which remembers which
/// listenables it read so `invalidate` and `dispose` can walk back up.
mixin RefListenableMixin {
  bool get isClosed;

  bool refIsValid(Ref ref);

  void mount(Ref ref) {
    if (isClosed) return;
    if (refIsValid(ref)) {
      ref.dependOn(this);
    }
  }

  /// Whether a plain `.value` read subscribes the scope that is reading it.
  ///
  /// Per node, on by default. Set it to `false` on one node and that node's
  /// `.value` only reads — every edge has to be declared explicitly with
  /// `hold(ref)` / `watch(context)`. `read()` / `TempRef` already behave this
  /// way regardless of the switch.
  bool autoHoldEnabled = true;

  /// Subscribes the scope reading right now, so a plain `.value` inside a
  /// build, a factory or a node recompute behaves like `hold(ref)`.
  ///
  /// Outside any scope ([_currentReader] is null) it does nothing: a top-level
  /// read stays inert. Skipped entirely while [autoHoldEnabledGlobal] or
  /// [autoHoldEnabled] is `false`.
  void _autoHold() {
    if (!autoHoldEnabledGlobal || !autoHoldEnabled) return;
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
      item.invalidate();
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
}

mixin RefProvidersMixin on Ref {
  /// Providers this ref reads; mirrored in each provider's dependents.
  ///
  /// Every ref keeps this list, so [Ref.invalidate] and [Ref.dispose] can walk
  /// it from any kind. What makes it weak is only how the *provider* stores it.
  final _providers = <RefListenableMixin>{};

  @override
  bool get hasProviders => _providers.isNotEmpty;

  /// Registers [provider] as something this ref reads.
  @override
  void dependOn(RefListenableMixin provider) {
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
  /// Used before a recreate: the providers stay alive and are read again while
  /// rebuilding, so the edges are rebuilt from scratch.
  @override
  void _detachProviders() {
    if (_providers.isEmpty) return;

    final providers = List.of(_providers);
    _providers.clear();
    for (var item in providers) {
      item.removeDependent(this);
    }
  }
}

/// A [Ref] that is weak by construction.
///
/// Use it for readers with no lifetime to speak of (one-shot lookups): it shows
/// up in `_weakRefs` only as a `WeakReference`, so it never keeps a
/// provider alive, and the provider turns itself into a weak holder once no
/// reader is left.
///
/// It keeps the same `_providers` list every ref does, so [dispose] can drop
/// every edge this handle read; [invalidate] is otherwise a no-op — a weak
/// reader has no local rebuild to trigger.
final class WeakRef extends Ref with RefProvidersMixin {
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
/// Weak like [WeakRef] — it never pins a provider — but [invalidate] rebuilds
/// that element, which is what `creator.watch(context)` relies on.
final class ElementRef extends Ref with RefProvidersMixin {
  new(this.element) : super(isTempRef: false);

  final WeakReference<Element> element;

  @override
  bool get isWeakRef => true;

  @override
  void invalidate() {
    if (_disposed) return;
    super.invalidate();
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
  void dependOn(RefListenableMixin provider) {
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
/// [ProviderContainerManager], which lets a container invalidate reach every ref
/// below it.
final class ProviderRef extends Ref
    with RefProvidersMixin, ProviderContainerMixin {
  new _inner({required this.onChanged, super.debugLabel}) : super();

  final VoidCallback onChanged;

  /// Binds this ref to the nearest container: the enclosing
  /// [ProviderContainer] scope, or [ProviderContainerManager.global].
  void resolveManager(BuildContext? context) {
    if (_manager != null) return;
    if (isWeakRef) return;
    if (_disposed) return;

    attachManager(ProviderContainerMixin.of(context));
  }

  @override
  void invalidate() {
    if (_disposed) return;
    super.invalidate();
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

  @override
  void invalidateAll() {
    invalidate();
  }

  /// Leaves the manager first, then closes like [Ref.dispose].
  @override
  void dispose() {
    detachManager();
    super.dispose();
  }
}
