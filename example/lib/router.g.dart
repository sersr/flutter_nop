// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'router.dart';

// **************************************************************************
// RouterGenerator
// **************************************************************************

// ignore_for_file: prefer_const_constructors

class Routes {
  Routes._();

  static Routes? _instance;

  static Routes init({
    bool newInstance = false,
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
    bool updateLocation = false,
    List<NavigatorObserver> observers = const [],
  }) {
    if (!newInstance && _instance != null) {
      return _instance!;
    }
    final instance = _instance = Routes._();
    instance._init(params, extra, groupId, observers, updateLocation);
    return instance;
  }

  void _init(
    Map<String, dynamic> params,
    Map<String, dynamic>? extra,
    Object? groupId,
    List<NavigatorObserver> observers,
    bool updateLocation,
  ) {
    __detail = NPage(
      useGroupId: true,
      path: 'detail/:id',
      pageBuilder: (entry) {
        var id = entry.params['id'];
        var tab = entry.queryParams['tab'];
        return MaterialIgnorePage(
          key: entry.pageKey,
          entry: entry,
          child: DetailPage(id: id, tab: tab),
        );
      },
    );

    __legacy = NPage(
      useGroupId: true,
      path: 'legacy/:id',
      redirectBuilder: redirectLegacy,
      pageBuilder: (entry) {
        var id = entry.params['id'];
        return MaterialIgnorePage(
          key: entry.pageKey,
          entry: entry,
          child: LegacyPage(id: id),
        );
      },
    );

    __profile = NPage(
      useGroupId: true,
      path: 'profile/:name',
      pageBuilder: (entry) {
        var name = entry.params['name'];
        var from = entry.queryParams['from'];
        var vip = entry.queryParams['vip'];
        if (vip is! bool?) {
          vip = jsonDecodeCustom(vip);
        }
        return MaterialIgnorePage(
          key: entry.pageKey,
          entry: entry,
          child: ProfilePage(name: name, from: from, vip: vip),
        );
      },
    );

    __settings = NPage(
      useGroupId: true,
      path: 'settings',
      pageBuilder: (entry) {
        return MaterialIgnorePage(
          key: entry.pageKey,
          entry: entry,
          child: const SettingsPage(),
        );
      },
    );

    _homePage = NPageMain(
      errorPageBuilder: buildErrorPage,
      pages: [__detail, __legacy, __profile, __settings],
      path: '/',
      pageBuilder: (entry) {
        return MaterialIgnorePage(
          key: entry.pageKey,
          entry: entry,
          child: const HomePage(),
        );
      },
    );

    _router = NRouter(
      rootPage: _homePage,
      restorationId: 'flutter_nop_example',
      params: params,
      extra: extra,
      groupId: groupId,
      observers: observers,
      updateLocation: updateLocation,
    );
  }

  late final NRouter _router;
  static NRouter get router => _instance!._router;
  late final NPage __detail;
  static NPage get _detail => _instance!.__detail;
  late final NPage __legacy;
  static NPage get _legacy => _instance!.__legacy;
  late final NPage __profile;
  static NPage get _profile => _instance!.__profile;
  late final NPage __settings;
  static NPage get _settings => _instance!.__settings;
  late final NPageMain _homePage;
  static NPageMain get homePage => _instance!._homePage;
}

class NavRoutes {
  NavRoutes._();

  /// [groupId]
  /// see: [NPage.newGroupKey]
  static RouterAction detail({
    required String id,
    String? tab,
    required dynamic groupId,
  }) {
    return RouterAction(
      Routes._detail,
      Routes.router,
      params: {'id': id},
      extra: {'tab': tab},
      groupId: groupId,
    );
  }

  /// [groupId]
  /// see: [NPage.newGroupKey]
  static RouterAction legacy({required String id, required dynamic groupId}) {
    return RouterAction(
      Routes._legacy,
      Routes.router,
      params: {'id': id},
      groupId: groupId,
    );
  }

  /// [groupId]
  /// see: [NPage.newGroupKey]
  static RouterAction profile({
    required String name,
    String? from,
    bool? vip,
    required dynamic groupId,
  }) {
    return RouterAction(
      Routes._profile,
      Routes.router,
      params: {'name': name},
      extra: {'from': from, 'vip': vip},
      groupId: groupId,
    );
  }

  /// [groupId]
  /// see: [NPage.newGroupKey]
  static RouterAction settings({required dynamic groupId}) {
    return RouterAction(Routes._settings, Routes.router, groupId: groupId);
  }

  /// [groupId]
  /// see: [NPage.newGroupKey]
  static RouterAction homePage({dynamic groupId}) {
    return RouterAction(Routes.homePage, Routes.router, groupId: groupId);
  }
}
