part of 'notifier_scope.dart';

/// What a graph node and a notifier have in common: their own [childRef].
///
/// Every node is both a reader and a listenable. [childRef] is that identity —
/// the ref the node mounts on everything it reads, and the ref that carries the
/// elements watching it. [RefListenableMixin.refIsValid] keeps it out of the
/// node's own dependents, and [handleInvalidated] is the single thing an
/// upstream change does.
///
/// Concrete nodes differ only below this line: a provider puts a slot on it,
/// a notifier puts a value on it.
mixin RefNodeMixin<R extends ProviderRef> on RefListenableMixin {
  /// The ref this node reads through. Typed per node, because a
  /// `_ProviderInstance` hands the factory a `ProviderRefParams`.
  R createChildRef();

  late final R childRef = createChildRef();

  /// A node this one read has changed. The slot layer rebuilds itself here; a
  /// notifier layer overrides it to schedule a recompute.
  void handleInvalidated() => markNeedsRecreate();

  @override
  bool refIsValid(Ref ref) => !identical(ref, childRef);

  /// Closes the node's own ref: its watched elements and its read edges.
  void closeNode() => childRef.dispose();
}
