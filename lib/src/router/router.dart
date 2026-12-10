import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nop/nop.dart';

import '../../flutter_nop.dart';
import '../dependence/dependence_observer.dart';
import 'web/history_state.dart';

part 'delegate.dart';
part 'page.dart';
part 'route_listener.dart';
part 'route_queue.dart';
part 'state.dart';

/// Example:
/// ```dart
/// final router = NRouter( ... );
/// ...
/// final app = MaterialApp(
///   restorationScopeId: 'restore Id', // immutable
///   builder: (context, child) {
///    return router.build(context);
/// },
///  title: 'router demo',
/// );
///
/// or:
///
/// final app = MaterialApp.router(
///   restorationScopeId: 'restore Id', // immutable
///   routerConfig: router,
///   title: 'router demo',
/// );
/// ```

class NRouter
    with DependenceManager<RouteNode>
    implements RouterConfig<RouteQueue> {
  NRouter({
    required this.rootPage,
    String? restorationId,
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
    this.observers = const [],
    this.updateLocation = false,
  }) {
    routerDelegate = NRouterDelegate(
      restorationId: restorationId,
      rootPage: rootPage,
      router: this,
    );
    routerDelegate.init(params, extra, groupId);
  }
  final NPageMain rootPage;
  final bool updateLocation;
  final List<NavigatorObserver> observers;

  /// Checks whether the given location is valid.
  bool isValid(String location) {
    return routerDelegate.isValid(location);
  }

  RouteQueueEntry? getEntryFromId(int id) {
    return routerDelegate.routeQueue.getEntryFromId(id);
  }

  static NRouter of(BuildContext context) {
    return maybeOf(context)!;
  }

  static NRouter? maybeOf(BuildContext? context) {
    final router = RouteRestorable.find(context);
    return router?.delegate.router;
  }

  RouteQueueEntry? ofEntry(BuildContext context) {
    final current = RouteQueueEntry.of(context);
    assert(current == null || routerDelegate.routeQueue.isCurrent(current));
    return current;
  }

  bool removeCurrent(BuildContext context, [dynamic result]) {
    final entry = ofEntry(context);
    if (entry != null) {
      entry._removeCurrent(result: result);
      return true;
    }
    return false;
  }

  @override
  final backButtonDispatcher = RootBackButtonDispatcher();

  @override
  RouteInformationParser<RouteQueue>? get routeInformationParser => null;

  @override
  RouteInformationProvider? get routeInformationProvider => null;

  @override
  late final NRouterDelegate routerDelegate;

  bool canPop() => routerDelegate.canPop();

  /// Used inside [MaterialApp].builder.
  Widget build(BuildContext context) {
    return routerDelegate.build(context);
  }

  RouteQueueEntry go(
    String location, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
  }) {
    return routerDelegate.go(
      location,
      params: params,
      extra: extra,
      groupId: groupId,
    );
  }

  RouteQueueEntry goPage(
    NPage page, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
  }) {
    return routerDelegate.goPage(
      page,
      params: params,
      extra: extra,
      groupId: groupId,
    );
  }

  RouteQueueEntry goUntil(String location, UntilFn until) {
    return routerDelegate.goUntil(location, until);
  }

  void popUntil(UntilFn test) {
    routerDelegate.popUntil(test);
  }

  void popUntilWithResult<T extends Object?>(UntilFn test, T? result) {
    routerDelegate.popUntilWithResult<T>(test, result);
  }

  void pop([Object? result]) {
    routerDelegate.pop(result);
  }

  void maybePop([Object? result]) {
    routerDelegate.maybePop();
  }

  /// dependence ------------------------------------
  late final _global = RouteNode();

  @override
  void clear() {
    super.clear();
    _global.clear();
  }

  ProviderContainerManager get globalDependence => _global.ref;

  T global<T, P>(InstanceCreator<T, P> creator, {Object? group, Object? key}) {
    return creator.get(_global.ref, group: group, key: key);
  }

  T globalParams<T, P extends Object>(
    InstanceCreatorParams<T, P> creator,
    P params, {
    Object? group,
    Object? key,
  }) {
    return creator.get(_global.ref, group: group, params, key: key);
  }

  T get<T, P extends Object?>(
    InstanceCreator<T, P> creator,
    BuildContext context, {
    Object? key,

    Object? group,
    bool useEntryGroup = true,
  }) {
    final dependence = getRouteDependence(context);

    if (useEntryGroup && group == null) {
      final entry = RouteQueueEntry.of(context);
      group ??= entry?.getGroup(T);
    }

    if (dependence case var dep?) {
      return creator.get(dep.ref, group: group, key: key);
    }
    return creator.get(_global.ref, group: group, key: key);
  }

  T getParams<T, P extends Object>(
    InstanceCreatorParams<T, P> creator,
    P params,
    BuildContext context, {
    Object? key,
    Object? group,
    bool useEntryGroup = true,
  }) {
    final dependence = getRouteDependence(context);

    if (useEntryGroup && group == null) {
      final entry = RouteQueueEntry.of(context);
      group ??= entry?.getGroup(T);
    }

    if (dependence case var dep?) {
      return creator.get(dep.ref, params, group: group, key: key);
    }
    return creator.get(_global.ref, params, group: group, key: key);
  }

  ProviderMixin<T> provider<T, P>(
    InstanceCreator<T, P> creator,
    BuildContext context, {
    Object? key,
    Object? group,
    bool useEntryGroup = true,
  }) {
    final dependence = getRouteDependence(context);

    if (useEntryGroup && group == null) {
      final entry = RouteQueueEntry.of(context);
      group ??= entry?.getGroup(T);
    }

    if (dependence case var dep?) {
      return creator.provider(dep.ref, group: group, key: key);
    }
    return creator.provider(_global.ref, group: group, key: key);
  }

  ProviderMixin<T> providerParams<T, P extends Object>(
    InstanceCreatorParams<T, P> creator,
    P params,
    BuildContext context, {
    Object? group,
    Object? key,
    bool useEntryGroup = true,
  }) {
    final dependence = getRouteDependence(context);

    if (useEntryGroup && group == null) {
      final entry = RouteQueueEntry.of(context);
      group ??= entry?.getGroup(T);
    }

    if (dependence case var dep?) {
      return creator.provider(dep.ref, group: group, params, key: key);
    }
    return creator.provider(_global.ref, group: group, params, key: key);
  }

  @override
  RouteNode createNode() => .new()..init(_global.ref);
}
