part of 'notifier_scope.dart';

/// What a graph node and a notifier have in common: their own [childRef].
///
/// Every node is both a reader and a listenable. [childRef] is that identity —
/// the ref the node mounts on everything it reads, and the ref that carries the
/// elements watching it. The node is its own childRef's owner, so
/// [RefListenableMixin.mount] drops a node that reads itself, and
/// [handleInvalidated] is the single thing an upstream change does.
///
/// Concrete nodes differ only below this line: a notifier puts a value on it,
/// a computed node recomputes it, and a keyed node carries its own params.
mixin RefNodeMixin<R extends Ref> on RefListenableMixin {
  /// The ref this node reads through. Typed per node, because a keyed node
  /// hands its builder a `RefParams`.
  R createChildRef();

  late final R childRef = createChildRef();

  /// A node this one read has changed. A notifier layer overrides it to
  /// schedule a recompute.
  void handleInvalidated() => invalidateDependents();

  /// Pushes the node's output out again, with nothing upstream having changed.
  ///
  /// The base does what an upstream change does ([handleInvalidated]); a
  /// notifier overrides it to publish its current value, and a computed node to
  /// recompute first. It never reaches the providers this node read.
  void refresh() => handleInvalidated();

  /// Closes the node's own ref: its watched elements and its read edges.
  void closeNode() => childRef.dispose();
}
