import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nop/nop.dart';

import '../change_notifier/notifier_scope.dart';
import 'web/history_state.dart';

part 'delegate.dart';
part 'page.dart';
part 'route_queue.dart';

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

class NRouter implements RouterConfig<RouteQueue> {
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

  bool removeCurrent(BuildContext context, [dynamic result]) {
    final entry = RouteQueueEntry.of(context);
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

  RouteQueue get routeQueue => routerDelegate.routeQueue;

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

  RouteQueueEntry goReplacement(
    String location, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
    Object? result,
    bool animated = true,
  }) {
    return routerDelegate.goReplacement(
      location,
      params: params,
      extra: extra,
      groupId: groupId,
      result: result,
      animated: animated,
    );
  }

  RouteQueueEntry goPageReplacement(
    NPage page, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
    Object? result,
    bool animated = true,
  }) {
    return routerDelegate.goPageReplacement(
      page,
      params: params,
      extra: extra,
      groupId: groupId,
      result: result,
      animated: animated,
    );
  }

  @Deprecated('use goPageReplacement.')
  RouteQueueEntry goPageRepalcement(
    NPage page,
    UntilFn test, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
    Object? result,
    bool animated = true,
  }) {
    return routerDelegate.goPageReplacement(
      page,
      params: params,
      extra: extra,
      groupId: groupId,
      result: result,
      animated: animated,
    );
  }

  RouteQueueEntry goUntil(String location, UntilFn until) {
    return routerDelegate.goUntil(location, until);
  }

  RouteQueueEntry goPageUntil(
    NPage page,
    UntilFn test, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
  }) {
    return routerDelegate.goPageUntil(
      page,
      test,
      params: params,
      extra: extra,
      groupId: groupId,
    );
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
    routerDelegate.maybePop(result);
  }

  static Object? getGroup(BuildContext context) {
    final entry = RouteQueueEntry.of(context);
    return entry?.groupId;
  }
}
