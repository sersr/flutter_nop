part of 'notifier_scope.dart';

/// The reader handle.
///
/// When a reader reads a provider, [RefListenableMixin.mount] stores **the ref
/// itself** as a dependent — held weakly, keyed by its identity — and later
/// pushes the change back by asking it to [invalidate]. Nothing else decides
/// whose edge it is: hold the ref and the edge lives, drop it and the edge goes.
/// A ref also remembers what it read, so [dispose] can walk back up.
///
/// ```dart
/// final ref = Ref();                       // a reader you keep
/// counter.watch(ref);                      // one edge, as long as ref lives
/// final local = Ref(onChanged: markDirty); // also runs a callback per change
/// ```
final class Ref with ChangeNotifier {
  new({this.onChanged, this.debugLabel});

  /// Providers this ref reads; mirrored in each provider's dependents.
  ///
  /// Lazily allocated: a ref that never mounts a provider never pays for the
  /// set, and one that does keeps it so [dispose] can walk back up.
  Set<RefListenableMixin>? _providers;

  /// Registers [provider] as something this ref reads.
  void dependOn(RefListenableMixin provider) {
    if (_disposed) {
      // A disposed ref has no lifetime left to walk the graph with: it is
      // registered directly and nothing else.
      provider.mount(this);
      return;
    }
    if ((_providers ??= <RefListenableMixin>{}).add(provider)) {
      provider.mount(this);
    }
  }

  /// Drops every dependency edge but keeps the ref open.
  ///
  /// Used before a recreate: the providers stay alive and are read again while
  /// rebuilding, so the edges are rebuilt from scratch.
  void _detachProviders() {
    final providers = _providers;
    if (providers == null || providers.isEmpty) return;

    final items = List.of(providers);
    providers.clear();
    for (var item in items) {
      item.unmount(this);
    }
  }

  /// What to do on top of [invalidate]. Everything a change does to a reader
  /// ends in [invalidate], so a reader that is not itself rebuildable — a node,
  /// a notifier, a plain closure — says it here.
  final VoidCallback? onChanged;

  final String? debugLabel;

  /// Marks this reader stale: notifies its own listeners, runs [onChanged], and
  /// rebuilds the elements watching it.
  ///
  /// Exceptions are logged instead of rethrown, so one broken listener cannot
  /// break the propagation loop.
  void invalidate() {
    if (_disposed) return;
    try {
      notifyListeners();
    } catch (e, s) {
      Log.e('$e\n$s');
    }
    try {
      onChanged?.call();
    } catch (_) {}
  }

  var _disposed = false;

  /// Closes the handle and drops the edges it already holds.
  ///
  /// Irreversible, and a no-op on a handle that is already closed. Detaching
  /// matters: the provider must learn that this reader is gone instead of
  /// waiting for the owner to be collected.
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _detachProviders();
    super.dispose();
  }
}

/// Elements that are reading right now, innermost last.
///
/// A scope is pushed for the duration of one element build and popped when it
/// returns. `.value` inside that window subscribes the element's own ref, the
/// way `watch(ref)` would, and attaches provider slots to the nearest
/// [ProviderContainer]'s manager. It is deliberately the only scope: a factory
/// or a node builder creates objects and runs their constructors, so a read
/// there would belong to whatever object happens to be constructed, not to the
/// provider; those places declare their edges explicitly with `watch(ref)`.
///
/// Everything is a stack of plain objects on purpose: no zone, so an exception
/// or an early return cannot leave a reader behind as long as the pusher pops
/// in `finally`.
final _readers = <BuildContext>[];

/// The scope a `.value` read should subscribe to, `null` for a plain read.
BuildContext? get _currentContext => _readers.isEmpty ? null : _readers.last;

/// Whether a plain `.value` read subscribes the scope that is reading it.
///
/// Global switch, on by default: `false` turns auto-read off for every node at
/// once, e.g. while bootstrapping or in a test. A read subscribes only when this
/// and the node's own [RefListenableMixin.autoHoldEnabled] are both `true`.
bool autoHoldEnabledGlobal = true;

/// Something a [Ref] can read and be notified by: the provider side of an edge.
///
/// Naming follows [Listenable]: a listener listens, a listenable is listened to.
/// This mixin is the latter. Every dependent is an *owner* — an element, a
/// state, a node, a provider instance — held through a [WeakReference] and keyed
/// by its identity, so the edge never keeps its reader alive and no external
/// bookkeeping (a manager, a ticket object) is needed to release it.
///
/// The ref side of the same edge is [Ref], which remembers which
/// listenables it read so `invalidate` and `dispose` can walk back up.
mixin RefListenableMixin {
  bool get isClosed;

  /// Who is reading this provider, keyed by `identityHashCode(owner)`.
  ///
  /// The value is always weak: an owner that nothing else references any more is
  /// collectable, and [_finalizer] drops the entry once it is gone. Nothing here
  /// pins a reader, and nothing here needs to be pinned by one.
  final _weakRefs = <AttachKey, WeakReference<Object>>{};

  late final _finalizer = Finalizer<Object>(removeWeakDependent);

  /// Strings, numbers, booleans and records carry no identity a
  /// [WeakReference] or a [Finalizer] could follow, so they cannot own an edge.
  static bool weakable(Object v) =>
      v is! String && v is! num && v is! bool && v is! Record;

  /// Whether a plain `.value` read subscribes the scope that is reading it.
  ///
  /// Per node, on by default. Set it to `false` on one node and that node's
  /// `.value` only reads — every edge has to be declared explicitly with
  /// `watch(ref)` / `watch(context)`. `read()` already behaves this way
  /// regardless of the switch.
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
  /// Outside an element build ([_currentContext] is null) it does nothing: a
  /// top-level read stays inert. Skipped entirely while [autoHoldEnabledGlobal]
  /// or [autoHoldEnabled] is `false`.
  void _autoHold() {
    if (!autoHoldEnabledGlobal || !autoHoldEnabled) return;
    final context = _currentContext;
    if (context == null) return;
    attachContainer(context);
    if (context is NotifyScopeElementMixin) {
      attachReader(context.ownRef);
    } else {
      attachReader(context);
    }
  }

  /// Hook for provider slots: a read inside an element build attaches to the
  /// nearest container scope. Nodes have no container lifetime and ignore it.
  void attachContainer(BuildContext context) {}

  /// `true` while the object is kept alive by a container manager.
  ///
  /// Only container-managed provider slots use it; nodes and legacy unmanaged
  /// slots keep the dependent-driven lifecycle.
  bool get isContainerManaged => false;

  /// `true` while at least one owner is registered.
  bool get hasDependents => _weakRefs.isNotEmpty;

  bool get hasNoDependents => _weakRefs.isEmpty;

  /// Registers whatever `watch` / `get` was handed.
  ///
  /// A [Ref] or a [ProviderBase] goes through its `dependOn` path, which keeps
  /// the reader-side list in step so the reader can detach its edges later;
  /// anything else — an element, a state, a bare owner — is mounted as it is.
  void attachReader(Object reader) {
    if (reader is Ref) {
      reader.dependOn(this);
    } else if (reader is ProviderBase) {
      _dependOnProvider(reader, this);
    } else {
      mount(reader);
    }
  }

  /// Registers [reader] as reading this provider.
  ///
  /// [reader] is the ref that read — the element's own ref for
  /// `watch(context)`, a factory's ref, a [ProviderBase] instance for
  /// `watch(this)`, or a ref the caller built and keeps. The edge is keyed by
  /// the reader's identity, so one ref reading this provider twice is one
  /// register and one [unmount].
  void mount(Object reader) {
    if (isClosed) return;

    // A provider reading itself would invalidate itself in a loop: the edge is
    // pointless, and dropping it replaces the old `refIsValid` check.
    if (identical(reader, this)) return;
    if (!weakable(reader)) {
      // No identity to keep the edge by: it can only count as a read.
      onTempRead();
      return;
    }

    final key = AttachKey(identityHashCode(reader));
    if (_weakRefs[key] case final prev?) {
      if (identical(prev.target, reader)) return;
      // The owner died and its identity hash was reused by another object: the
      // entry belongs to nobody, install the new one in its place.
      _drop(key);
    }

    // The weak handle doubles as the finalizer's detach token: a dart int cannot
    // be one, and this way an entry costs exactly one map slot and one handle.
    final handle = WeakReference(reader);
    _weakRefs[key] = handle;
    // The finalizer fires with the reader, so an edge nobody removes by hand
    // still dies with the ref it belongs to.
    _finalizer.attach(reader, key, detach: handle);
    onDependentsChanged();
  }

  /// Drops the edge [reader] holds, if it still holds it.
  ///
  /// The identity check keeps a reused hash from removing somebody else's edge.
  void unmount(Object reader) {
    final key = AttachKey(identityHashCode(reader));
    if (!identical(_weakRefs[key]?.target, reader)) return;
    _drop(key);
  }

  /// Removes one edge and unbinds its finalizer.
  void _drop(Object key) {
    if (_weakRefs.remove(key) case final handle?) {
      _finalizer.detach(handle);
      onDependentsChanged();
    }
  }

  /// Finalizer callback: the owner was collected, so its edge is already gone.
  void removeWeakDependent(Object key) {
    if (_weakRefs.remove(key) == null) return;
    onDependentsChanged();
  }

  /// Drops every edge at once, for a provider that is being closed.
  void _clearDependents() {
    if (_weakRefs.isEmpty) return;
    for (final handle in _weakRefs.values) {
      _finalizer.detach(handle);
    }
    _weakRefs.clear();
  }

  void markNeedsRecreate() {
    // Nobody is registered: the cached object is stale and there is nobody to
    // tell. The holder drops it now instead of waiting for the dispose timer,
    // and the next read builds a fresh one — no dirty flag has to survive the
    // gap between the two. A container-managed slot keeps its object even with
    // no readers: its lifetime belongs to the container, not to this set.
    if (hasNoDependents && !isContainerManaged) {
      onNoDependents();
      return;
    }

    // Rebuild now and compare with the object on the slot. A factory that reads
    // from a cache hands back the same object (or an equal one), and then
    // nothing downstream can observe a change: stop the cascade instead of
    // rebuilding every dependent.
    if (recreateUnchanged()) return;

    // Every reader is told. One is released on its own schedule (collect,
    // dispose), so skipping it here would leave a live element on a stale
    // object.
    for (final e in _weakRefs.entries.toList()) {
      if (e.value.target case final target?) _invalidate(e.key, target);
    }
  }

  /// Tells one owner that what it read has changed.
  ///
  /// This is what the deleted manager used to do through a ticket ref: the owner
  /// itself decides how it rebuilds, so no ticket object has to exist for it.
  /// An owner whose type has no rebuild meaning (a bare `Object`) is simply not
  /// told: give it a real identity — an element, a state, a node, a notifier.
  void _invalidate(Object key, Object target) {
    try {
      switch (target) {
        case RefNodeMixin<Ref> node:
          node.handleInvalidated();
        case Element element when element.mounted:
          element.markNeedsBuild();
        case State state when state.mounted:
          if (state.context case Element element when element.mounted) {
            element.markNeedsBuild();
          } else {
            // ignore: invalid_use_of_protected_member
            state.setState(() {});
          }
        case Rebuildable rebuildable when rebuildable.mounted:
          rebuildable.markNeedsBuild();
        case Ref ref when !ref._disposed:
          ref.invalidate();
        case ProviderBase():
          // An instance's own `watch(this)` is a read edge only: a change
          // upstream never rebuilds the instance, the factory owns that decision.
          break;
        // ignore: invalid_use_of_protected_member
        case ChangeNotifier notifier when notifier.hasListeners:
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          notifier.notifyListeners();
      }
    } catch (e, s) {
      Log.e('$e\n$s');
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

  /// A one-shot read: nothing is registered, but it still counts as a read, so
  /// the provider restarts its grace countdown.
  void onTempRead();
}

/// An owner that can be told to rebuild.
///
/// [mount] stores such an owner like any other — [mounted] is what decides
/// whether telling it is still worth anything.
mixin Rebuildable {
  void markNeedsBuild();
  bool get mounted;
}

/// A ref that also carries the typed params of the factory it belongs to.
///
/// `InstanceCreatorParams` receives this, so a provider factory's ref holds both
/// the edge and the params it was read with.
final class RefParams<P> extends Ref {
  new({super.onChanged, required this.params, super.debugLabel});

  /// Typed parameters of this ref. `InstanceCreatorParams` uses them as part
  /// of the cache key, so two refs with different [params] never share an
  /// instance.
  final P params;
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
