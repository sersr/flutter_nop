import 'package:material_ui/material_ui.dart';

import '../../change_notifier.dart';

abstract mixin class DependenceManager<T extends RouteNode> {
  final _caches = Map<Object, T>.identity();

  T? get _currentDependence => _caches.values.lastOrNull;

  void clear() {
    final caches = List.of(_caches.values);
    _caches.clear();
    for (var cache in caches) {
      cache.close();
    }
  }

  T createNode();
  T? getRouteDependence(BuildContext context) {
    final route = ModalRoute.of(context);

    if (route == null) return _currentDependence;

    final value = _caches[route];
    if (value != null) return value;
    final currentRouteDep = createNode();

    _caches[route] = currentRouteDep;

    route.completed.whenComplete(() {
      _caches.remove(route);
      currentRouteDep.close();
    });

    return currentRouteDep;
  }
}
