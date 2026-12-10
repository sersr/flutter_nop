part of 'notifier_scope.dart';

mixin class RouteNode {
  final ref = ProviderContainerManager();

  /// Registers the route's container to [manager] so a refresh of the parent
  /// reaches this route, and [close] can unregister it again.
  void init(ProviderContainerManager manager) {
    ref.attachManager(manager);
  }

  void close() {
    if (ref._disposed) return;
    ref._close();
  }

  void clear() {
    if (ref._disposed) return;
    ref._detachProviders();
  }
}
