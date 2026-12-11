part of 'notifier_scope.dart';

class RouteNode {
  final container = ProviderContainerManager();

  /// Registers the route's container to [manager] so a refresh of the parent
  /// reaches this route, and [close] can unregister it again.
  void init(ProviderContainerManager manager) {
    container.attachManager(manager);
  }

  Ref attach(BuildContext context, Object debugObj) {
    return container.attach(context, debugObj);
  }

  void close() {
    if (container._disposed) return;
    container.dispose();
  }

  void clear() {
    if (container._disposed) return;
    container.clearContext();
  }
}
