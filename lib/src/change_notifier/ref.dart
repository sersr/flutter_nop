part of 'notifier_scope.dart';

/// The handle a provider keeps for one thing that reads it.
///
/// When a provider is read, [RefListenableMixin.mount] stores this handle as a
/// dependent, and later pushes changes back through [invalidate]. Which kind it
/// is decides whether the provider can be released: [WeakRef] and [TempRef]
/// never pin it, [StrongRef] pins it until [dispose]. Build one with
/// [Ref.weakRef], [Ref.strongRef], [Ref.providerRef] or [Ref.tempRef] — the
/// class itself is not instantiable.
abstract class Ref with ChangeNotifier {
  new({this.debugLabel});
  factory strongRef({required Object owner, String? debugLabel}) =>
      StrongRef(owner: owner, debugLabel: debugLabel);
  factory weakRef({String? debugLabel}) = WeakRef.new;
  factory providerRef({
    required VoidCallback onChanged,
    required Object owner,
    String? debugLabel,
  }) = ProviderRef._inner;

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

  /// `true` when this handle cannot pin a provider, so it has to be registered
  /// as a weak edge.
  ///
  /// Decided by [owner] alone: a ref with nothing to tie its lifetime to cannot
  /// be released reliably, so it never becomes a strong dependent. That is
  /// exactly the case for [WeakRef] and [TempRef], which carry none.
  bool get isWeakRef => owner == null;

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

  /// The object this ref's lifetime follows, when it has one. Only a
  /// [StrongRef] carries it; `null` for every other kind.
  WeakReference<Object>? get owner => null;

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
/// A scope is pushed for the duration of one element build and popped when it
/// returns. `.value` inside that window subscribes the element, the way
/// `watch(ref)` would. It is deliberately the only scope: a factory or a node
/// builder creates objects and runs their constructors, so a read there would
/// belong to whatever object happens to be constructed, not to the provider;
/// those places declare their edges explicitly with `watch(ref)`.
///
/// Everything is a stack of plain objects on purpose: no zone, so an exception
/// or an early return cannot leave a reader behind as long as the pusher pops
/// in `finally`.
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

  /// Records the edge only. The public entry point is `watch(obj)`, which is
  /// this plus a read of whatever type it is mixed into; the auto-hold path
  /// must not read, or every `.value` would compute twice — once here and once
  /// in its own getter.
  void _attachRef(Ref ref) {
    if (isClosed) return;
    if (refIsValid(ref)) {
      ref.dependOn(this);
    }
  }

  /// Whether a plain `.value` read subscribes the scope that is reading it.
  ///
  /// Per node, on by default. Set it to `false` on one node and that node's
  /// `.value` only reads — every edge has to be declared explicitly with
  /// `watch(ref)` / `watch(context)`. `read()` / `TempRef` already behave this
  /// way regardless of the switch.
  bool autoHoldEnabled = true;

  /// Subscribes the element that is building right now, so a plain `.value` in
  /// a widget build behaves like `watch(ref)`.
  ///
  /// An element build is the only place a read scope is pushed. A provider
  /// factory and a node builder create objects and run their constructors, so
  /// a read there would be recorded against the provider that happens to be
  /// building rather than the object being constructed; both of them receive a
  /// ref and declare their edges with `watch(ref)` instead.
  ///
  /// Outside an element build ([_currentReader] is null) it does nothing: a
  /// top-level read stays inert. Skipped entirely while [autoHoldEnabledGlobal]
  /// or [autoHoldEnabled] is `false`.
  void _autoHold() {
    if (!autoHoldEnabledGlobal || !autoHoldEnabled) return;
    if (_currentReader case final ref?) _attachRef(ref);
  }

  /// Refs that own a lifetime: kept alive here, and they keep the object alive.
  ///
  /// Only [StrongRef] (and its subclasses: [ProviderRef], [AttachRef]) ends up
  /// here, keyed by [Ref._cacheKey]. [Ref.dispose] takes it out again, and so
  /// does [_strongRefFinalizer] once the owner of a ref nobody closed is
  /// collected — a provider with a strong ref is never released.
  final _strongRefs = <Object, Ref>{};

  /// Refs that read this provider, keyed by [Ref._cacheKey] and held through a
  /// [WeakReference] so they can be collected. Entries are dropped by
  /// [_weakRefFinalizer] once the ref dies.
  final _weakRefs = <Object, WeakReference<Ref>>{};

  late final _weakRefFinalizer = Finalizer<Object>(removeWeakDependent);

  late final _strongRefFinalizer = Finalizer<Object>(removeStrongDependent);

  bool get hasDependents => _strongRefs.isNotEmpty || _weakRefs.isNotEmpty;

  bool get hasNoDependents => _strongRefs.isEmpty && _weakRefs.isEmpty;

  /// `true` when nothing strong reads this provider, i.e. when the holder is
  /// allowed to demote or release the object. Strength is decided by
  /// [_strongRefs] alone: weak readers, and the absence of any reader, never
  /// make a provider strong.
  bool get hasNoStrongReaders => _strongRefs.isEmpty;

  bool get hasStrongRefs => _strongRefs.isNotEmpty;

  void addDependent(Ref ref) {
    // No owner to bind the lifetime to: the edge can only be weak, otherwise
    // nothing but an explicit `dispose` could ever release it.
    final owner = ref.owner?.target;
    if (owner == null) {
      if (_weakRefs.containsKey(ref._cacheKey)) {
        return;
      }
      _weakRefs[ref._cacheKey] = .new(ref);
      _weakRefFinalizer.attach(ref, ref._cacheKey, detach: ref._cacheKey);
      onDependentsChanged();
      return;
    }

    if (_strongRefs.containsKey(ref._cacheKey)) {
      return;
    }
    _strongRefs[ref._cacheKey] = ref;
    // A ref nobody disposes would pin this provider forever: the finalizer fires
    // with the owner, so the edge dies with the object it belongs to.
    _strongRefFinalizer.attach(owner, ref._cacheKey, detach: ref._cacheKey);
    onDependentsChanged();
  }

  void removeDependent(Ref ref) {
    if (_strongRefs.remove(ref._cacheKey) != null) {
      _strongRefFinalizer.detach(ref._cacheKey);
      onDependentsChanged();
      return;
    }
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

  void removeStrongDependent(Object key) {
    if (_strongRefs.remove(key) != null) {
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
    final strong = _strongRefs.values.toList();
    final weak = [
      for (var e in _weakRefs.values)
        if (e.target case final Ref ref) ref,
    ];
    for (var item in strong) {
      item.invalidate();
    }
    for (var item in weak) {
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
  new({super.debugLabel}) : super();
}

/// A [Ref] with a lifetime: it pins everything it reads.
///
/// Every edge is stored twice — here in [_providers] and in the provider's
/// dependents — so a change reaches it, and a provider can tell from its
/// `_strongRefs` that it must not be released. Strength ends through [dispose],
/// which is mandatory: a strong ref left open keeps every provider it read alive
/// for as long as it lives.
///
/// [owner] is the object this ref belongs to. The provider receiving it attaches
/// a finalizer to that owner and drops the edge once the owner is collected,
/// which is what keeps a ref nobody closed from pinning forever.
final class StrongRef extends Ref with RefProvidersMixin {
  new({required Object owner, super.debugLabel}) : owner = WeakReference(owner);

  /// The object this ref's lifetime follows. Weak, so a ref never keeps its
  /// owner alive.
  @override
  final WeakReference<Object> owner;

  static T run<T>(T Function(Ref ref) task) {
    final owner = Object();
    final ref = StrongRef(owner: owner);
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

/// An owner that can be told to rebuild.
///
/// The manager hands out one [AttachRef] per such owner, and [AttachRef.invalidate]
/// maps onto [markNeedsBuild]. [mounted] is what decides whether that ref is
/// still worth keeping.
mixin Rebuildable {
  void markNeedsBuild();
  bool get mounted;
}

/// The ref a [ProviderContainerManager] hands out for one attached owner.
///
/// Strong: the manager owns its lifetime and disposes it once the owner
/// unmounts or is collected, so the providers this owner read are pinned for
/// exactly as long as the owner exists. [invalidate] rebuilds that owner, which
/// is what `creator.watch(context)` relies on.
final class AttachRef extends StrongRef {
  new(Object owner) : super(owner: owner);

  bool get mounted {
    final target = owner.target;
    if (target == null) return false;
    switch (target) {
      case Rebuildable target:
        return target.mounted;
      case Element target:
        return target.mounted;
      case State state:
        return state.mounted;
      case Ref target:
        return !target._disposed;
      case ChangeNotifier target:
        return target.hasListeners;
      case _:
        return true;
    }
  }

  @override
  void invalidate() {
    if (_disposed) return;
    super.invalidate();
    markNeedsBuild();
  }

  void markNeedsBuild() {
    final target = owner.target;
    if (target == null) return;
    switch (target) {
      case Rebuildable target when target.mounted:
        target.markNeedsBuild();
      case Element target when target.mounted:
        target.markNeedsBuild();
      case State state when state.mounted:
        if (state.context case Element element when element.mounted) {
          element.markNeedsBuild();
        } else {
          // ignore: invalid_use_of_protected_member
          state.setState(() {});
        }
      case Ref target when !target._disposed:
        target.invalidate();
      case ChangeNotifier target when target.hasListeners:
        target.notifyListeners();
    }
  }
}

/// A [Ref] that reads once and registers nothing.
///
/// It never becomes a dependent, so it can neither pin a provider nor promote a
/// weakly held object. It still counts as a read: the provider restarts its
/// grace countdown for it, so a provider kept alive only by `tempRef` reads is
/// released one `grace` after the last of them.
final class TempRef extends Ref {
  new({super.debugLabel}) : super();
  @override
  bool get hasProviders => false;

  @override
  void dependOn(RefListenableMixin provider) {
    provider.onTempRead();
  }
}

final class ProviderRefParams<P> extends ProviderRef {
  new _inner({
    required super.onChanged,
    required this.params,
    required super.owner,
  }) : super._inner();

  /// Typed parameters of this ref. `InstanceCreatorParams` uses them as part
  /// of the cache key, so two refs with different [params] never share an
  /// instance.
  final P params;
}

/// A [Ref] that belongs to a container: it registers itself to one
/// [ProviderContainerManager], which lets a container invalidate reach every ref
/// below it.
final class ProviderRef extends StrongRef {
  new _inner({required this.onChanged, required super.owner, super.debugLabel});

  final VoidCallback onChanged;

  @override
  void invalidate() {
    if (_disposed) return;
    super.invalidate();
    try {
      onChanged();
    } catch (_) {}
  }
}
