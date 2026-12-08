part of 'notifier_scope.dart';

mixin class RouteNode {
  final owner = ProviderOwner(() {});

  void close() {
    owner._close();
  }

  void clear() {
    owner._clear();
  }
}
