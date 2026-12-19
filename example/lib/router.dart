import 'package:flutter_nop/router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nop/nop.dart';

import 'app_log.dart';
import 'pages/detail_page.dart';
import 'pages/error_page.dart';
import 'pages/home_page.dart';
import 'pages/legacy_page.dart';
import 'pages/profile_page.dart';
import 'pages/settings_page.dart';

part 'router.g.dart';

@RouterMain(
  restorationId: 'flutter_nop_example',
  errorBuilder: buildErrorPage,
  page: HomePage,
  pages: [
    RouterPage(name: 'detail', page: DetailPage, requiredGroupId: true),
    RouterPage(
      name: 'legacy',
      page: LegacyPage,
      redirectFn: redirectLegacy,
      requiredGroupId: true,
    ),
    RouterPage(name: 'profile', page: ProfilePage, requiredGroupId: true),
    RouterPage(name: 'settings', page: SettingsPage, requiredGroupId: true),
  ],
)
NRouter get appRouter => Routes.router;

/// Not part of the route tree: an `isErrorPage` NPage used by the error entry.
final errorPage = NPage(
  path: '/error',
  pageBuilder: (entry) => MaterialIgnorePage(
    key: entry.pageKey,
    entry: entry,
    child: ErrorPage(location: entry.path),
  ),
);

RouteQueueEntry buildErrorPage(
  String location,
  Map params,
  Map extra,
  Object? groupId,
) {
  AppLog.add(LogKind.route, 'route not found: $location');
  return RouteQueueEntry.error(
    path: location,
    nPage: errorPage,
    params: params,
    queryParams: extra,
    groupId: groupId,
  );
}

RouteQueueEntry redirectLegacy(RouteQueueEntry entry) {
  final id = entry.params['id'] as String;
  AppLog.add(LogKind.route, 'redirect /legacy/$id -> /detail/old-$id');
  return entry.redirect(
    page: Routes._detail,
    params: {'id': 'old-$id'},
    queryParams: Map<String, dynamic>.from(entry.queryParams),
    groupId: entry.groupId,
  );
}

class LogNavigatorObserver extends NavigatorObserver {
  String _describe(Route<dynamic>? route) {
    if (route == null) return '-';
    if (route.settings case RouteQueueEntryPage page) {
      return '${page.entry.path} (id=${page.entry.id})';
    }
    return route.settings.name ?? route.runtimeType.toString();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppLog.add(LogKind.route, 'push ${_describe(route)}');
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppLog.add(LogKind.route, 'pop ${_describe(route)}');
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    AppLog.add(
      LogKind.route,
      'replace ${_describe(oldRoute)} -> ${_describe(newRoute)}',
    );
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppLog.add(LogKind.route, 'remove ${_describe(route)}');
  }
}