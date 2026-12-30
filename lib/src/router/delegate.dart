part of 'router.dart';

typedef UntilFn = bool Function(RouteQueueEntry? entry, Route route);
typedef EntryFn = bool Function(RouteQueueEntry entry);

class RouteRestorable extends StatefulWidget {
  const RouteRestorable({
    super.key,
    this.restorationId,
    required this.delegate,
    required this.child,
  });
  final String? restorationId;
  final Widget child;
  final NRouterDelegate delegate;
  RouteQueue get routeQueue => delegate._routeQueue;

  static RouteRestorableState? maybeOf(BuildContext context) {
    return find(context);
  }

  static RouteRestorableState? find(BuildContext? context) {
    final scope = context?.getInheritedWidgetOfExactType<_NRouterScope>();
    return scope?.state;
  }

  @override
  State<RouteRestorable> createState() => RouteRestorableState();
}

class _NRouterScope extends InheritedWidget {
  const _NRouterScope({
    required this.routeQueue,
    this.state,
    required super.child,
  });
  final RouteQueue routeQueue;
  final RouteRestorableState? state;

  @override
  bool updateShouldNotify(covariant _NRouterScope oldWidget) {
    return routeQueue != oldWidget.routeQueue || state != oldWidget.state;
  }
}

class RouteRestorableState extends State<RouteRestorable>
    with WidgetsBindingObserver, RestorationMixin {
  NRouterDelegate get delegate => widget.delegate;
  RouteQueue get routeQueue => delegate.routeQueue;

  @override
  Widget build(BuildContext context) {
    return _NRouterScope(
      routeQueue: routeQueue,
      state: this,
      child: widget.child,
    );
  }

  /// internal state
  late _RouteQueueRestoration _restoration;

  @override
  void initState() {
    super.initState();
    _restoration = _RouteQueueRestoration(routeQueue);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  Future<bool> didPopRoute() {
    return delegate.maybePop();
  }

  /// The browser address bar and the local address may differ;
  /// the local address is not encoded with [Uri], and encoding it could still
  /// cause problems (e.g. a space has two forms '+' and '%2B'), so
  /// [RouteInformation.uri] is not used.
  ///
  /// `stateEntry` is read from [RouteInformation.state].
  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) {
    if (!delegate.updateLocation) return SynchronousFuture(false);

    final state = routeInformation.state;
    final stateEntry = RouteQueue.getLast(state, delegate);

    if (stateEntry != null) {
      // The history entry may point at an entry already in the stack (a
      // multi-step back jump) or at one that was popped (forward). Reuse the
      // existing entry instead of inserting a duplicate page key.
      final existing = routeQueue.findByPageKey(stateEntry.pageKey);
      if (existing != null) {
        if (!identical(existing, routeQueue.current)) {
          while (routeQueue.current != null &&
              !identical(routeQueue.current, existing)) {
            routeQueue.current!._removeCurrent(refresh: false, update: false);
          }
          routeQueue.refresh();
        }
        return SynchronousFuture(true);
      }

      routeQueue.insert(stateEntry, update: false);
      return SynchronousFuture(true);
    }

    final uri = routeInformation.uri;
    final realParams = <String, dynamic>{};

    final route = delegate.rootPage.getPageFromLocation(uri.path, realParams);
    if (route == null) {
      return SynchronousFuture(false);
    }

    final pageKey = delegate.newPageKey(prefix: 'p+');
    final entry = delegate._redirect(
      RouteQueueEntry(
        params: realParams,
        nPage: route,
        queryParams: uri.queryParameters,
        pageKey: pageKey,
      ),
    );
    routeQueue.insert(entry, update: false);
    return SynchronousFuture(true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _restoration.dispose();
    super.dispose();
  }

  @override
  String? get restorationId => widget.restorationId;

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_restoration, '_routes');
  }
}

class NRouterDelegate extends RouterDelegate<RouteQueue>
    with PopNavigatorRouterDelegateMixin, ChangeNotifier {
  NRouterDelegate({
    this.restorationId,
    required this.rootPage,
    required this.router,
  });
  final String? restorationId;
  final NPageMain rootPage;
  final NRouter router;

  bool get updateLocation => router.updateLocation;

  void init(
    Map<String, dynamic> params,
    Map<String, dynamic>? extra,
    Object? groupId,
  ) {
    WidgetsFlutterBinding.ensureInitialized();
    if (_restore()) return;

    RouteQueueEntry? entry;
    final defaultName =
        WidgetsBinding.instance.platformDispatcher.defaultRouteName;

    if (defaultName != '/') {
      entry = _parse(defaultName);
    }

    entry ??= createEntry(
      rootPage,
      params: params,
      extra: extra,
      groupId: groupId,
    );

    routeQueue.insert(entry);
    assert(routeQueue.current == entry);
  }

  bool _restore() {
    if (!updateLocation) return false;
    if (historyState case {'state': Map data}) {
      // assert(Log.w('state: ${data.logPretty()}', showTag: false));
      final n = RouteQueue.fromJson(data, this);
      if (n != null) {
        routeQueue._copyFrom(n);
        return true;
      }
    }

    return false;
  }

  late final _observer = _RouteQueueObserver(router);

  Route? get topRoute => _observer.topRoute;

  late final navObservers = [_observer, ...router.observers];
  @override
  Widget build(BuildContext context) {
    return RouteRestorable(
      restorationId: restorationId,
      delegate: this,
      child: AnimatedBuilder(
        animation: _routeQueue,
        builder: (context, child) {
          return Navigator(
            pages: _routeQueue.pages,
            key: navigatorKey,
            observers: navObservers,
            onDidRemovePage: _onDidRemovePage,
          );
        },
      ),
    );
  }

  // The queue is the source of truth; page removal is driven by entries.
  static void _onDidRemovePage(Page page) {}

  late final _routeQueue = RouteQueue(this);

  RouteQueue get routeQueue => _routeQueue;

  RouteQueueEntry _parse(
    String location, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
  }) {
    final Uri uri;
    try {
      uri = Uri.parse(location);
    } on FormatException {
      return rootPage.errorBuild(location, params, extra ?? const {}, groupId);
    }

    String? path = location;
    Map<String, dynamic> query = uri.queryParameters;
    if (extra != null && extra.isNotEmpty) {
      query = extra;
      path = null;
    }
    if (path != null && params.isNotEmpty) {
      path = null;
    }

    final realParams = <String, dynamic>{};
    final route = rootPage.getPageFromLocation(uri.path, realParams, params);
    if (route == null) {
      return rootPage.errorBuild(location, params, extra ?? const {}, groupId);
    }

    return RouteQueueEntry(
      path: path,
      nPage: route,
      params: realParams,
      queryParams: query,
      groupId: groupId,
      pageKey: newPageKey(),
    );
  }

  RouteQueueEntry _redirect(RouteQueueEntry entry) {
    final newEntry = entry.nPage.redirect(
      entry,
      builder: rootPage.redirectBuilder,
    );

    assert(newEntry.pageKey == entry.pageKey);
    if (!identical(newEntry, entry)) {
      newEntry._transitionTasks.addAll(entry._transitionTasks);
    }
    return newEntry;
  }

  RouteQueueEntry _run(RouteQueueEntry entry) {
    entry = _redirect(entry);
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      // Called while building: insert after the frame. The entry stays
      // unattached until then, so `entry.remove()` before the frame cancels it
      // and `insert` skips disposed entries.
      SchedulerBinding.instance.addPostFrameCallback((timeStamp) {
        _routeQueue.insert(entry);
      });
    } else {
      _routeQueue.insert(entry);
    }
    return entry;
  }

  RouteQueueEntry createEntry(
    NPage page, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
  }) {
    // assert(rootPage.contains(page));

    return RouteQueueEntry(
      params: params,
      nPage: page,
      queryParams: extra ?? const {},
      groupId: groupId,
      pageKey: newPageKey(),
    );
  }

  final random = Random();

  static const _pageKeyChars =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

  ValueKey<String> newPageKey({String prefix = 'n+'}) {
    final key = String.fromCharCodes(
      List.generate(
        24,
        (_) => _pageKeyChars.codeUnitAt(random.nextInt(_pageKeyChars.length)),
      ),
    );

    return ValueKey('$prefix$key');
  }

  bool isValid(String location) {
    try {
      final uri = Uri.parse(location);
      final path = uri.path;
      return rootPage.getPageFromLocation(path) != null;
    } on FormatException {
      return false;
    }
  }

  RouteQueueEntry go(
    String location, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
  }) {
    final entry = _parse(
      location,
      params: params,
      extra: extra,
      groupId: groupId,
    );

    return _run(entry);
  }

  RouteQueueEntry goPage(
    NPage page, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
  }) {
    final entry = createEntry(
      page,
      params: params,
      extra: extra,
      groupId: groupId,
    );
    return _run(entry);
  }

  RouteQueueEntry goReplacement(
    String location, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
    Object? result,
    bool animated = true,
  }) {
    final entry = _parse(
      location,
      params: params,
      extra: extra,
      groupId: groupId,
    );
    return _goReplacement(entry, result, animated);
  }

  RouteQueueEntry goPageReplacement(
    NPage page, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
    Object? result,
    bool animated = true,
  }) {
    final entry = createEntry(
      page,
      params: params,
      extra: extra,
      groupId: groupId,
    );
    return _goReplacement(entry, result, animated);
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
    return goPageReplacement(
      page,
      params: params,
      extra: extra,
      groupId: groupId,
      result: result,
      animated: animated,
    );
  }

  RouteQueueEntry _goReplacement(
    RouteQueueEntry entry,
    Object? result,
    bool animated,
  ) {
    entry = _redirect(entry);
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!entry._disposed) _applyReplacement(entry, result, animated);
      });
    } else {
      _applyReplacement(entry, result, animated);
    }
    return entry;
  }

  void _applyReplacement(
    RouteQueueEntry newEntry,
    Object? result,
    bool animated,
  ) {
    final queue = _routeQueue;

    final topRoute = _observer.topRoute;
    bool removed = false;
    RouteQueueEntry? topEntry;

    if (topRoute != null) {
      topEntry = queue.getEntry(topRoute);
      if (topEntry == null) {
        assert(topRoute.isActive && topRoute.isCurrent);

        // call NavigatorState._updatePages first.
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (topRoute.isActive) {
            navigatorKey.currentState?.removeRoute(topRoute);
            // ignore: invalid_use_of_protected_member
            topRoute.didComplete(result);
          }
        });
        removed = true;
      }
    }
    if (!removed) {
      queue.current?._removeCurrent(
        result: result,
        refresh: false,
        update: false,
      );
    }

    if (topEntry != null && !animated) {
      newEntry.replace(topEntry.pageKey);
    }

    queue.insert(newEntry, replace: !removed);
  }

  void popUntilNav(UntilFn test) {
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    nav.popUntil((route) {
      if (route.settings case RouteQueueEntryPage page) {
        return test(page.entry, route);
      }
      return test(null, route);
    });
  }

  void popUntilWithResult<T extends Object?>(UntilFn test, T? result) {
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    nav.popUntilWithResult<T>((route) {
      if (route.settings case RouteQueueEntryPage page) {
        return test(page.entry, route);
      }
      return test(null, route);
    }, result);
  }

  RouteQueueEntry goUntil(String location, UntilFn test) {
    popUntilNav(test);
    return go(location);
  }

  RouteQueueEntry goPageUntil(
    NPage page,
    UntilFn test, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
  }) {
    popUntilNav(test);
    return goPage(page, params: params, extra: extra, groupId: groupId);
  }

  bool canPop() => navigatorKey.currentState?.canPop() ?? !_routeQueue.isSingle;
  Future<bool> maybePop([Object? result]) =>
      navigatorKey.currentState?.maybePop(result) ?? SynchronousFuture(false);

  void popUntil(UntilFn test) {
    popUntilNav(test);
  }

  void pop([Object? result]) {
    navigatorKey.currentState?.pop(result);
  }

  RouteQueueEntry pushAndRemoveUntil(RouteQueueEntry entry, EntryFn test) {
    entry = _redirect(entry);
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      // Called while building: apply after the frame so the queue is not
      // mutated during build. `entry.remove()` before the frame cancels it.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!entry._disposed) _applyPushAndRemoveUntil(entry, test);
      });
    } else {
      _applyPushAndRemoveUntil(entry, test);
    }
    return entry;
  }

  void _applyPushAndRemoveUntil(RouteQueueEntry newEntry, EntryFn test) {
    final queue = _routeQueue;
    RouteQueueEntry? keep = queue.current;
    while (keep != null && !test(keep)) {
      keep = keep.pre;
    }
    _dismissPagelessRoutesAbove(keep);
    queue.removeAboveAndInsert(newEntry, keep);
  }

  /// Removes pageless routes (dialogs, bottom sheets, routes pushed directly
  /// with `Navigator.push`) that sit above [keep]'s page route. Page routes
  /// themselves are removed through the route queue. When [keep] is null every
  /// pageless route is removed.
  void _dismissPagelessRoutesAbove(RouteQueueEntry? keep) {
    final nav = navigatorKey.currentState;
    if (nav == null) return;

    final routes = List<Route>.of(_observer.routes);
    var index = -1;
    if (keep != null) {
      index = routes.indexWhere((route) {
        final settings = route.settings;
        return settings is RouteQueueEntryPage &&
            identical(settings.entry, keep);
      });
      if (index < 0) return;
    }

    for (var i = routes.length - 1; i > index; i--) {
      final route = routes[i];
      if (route.settings is RouteQueueEntryPage) continue;
      nav.removeRoute(route);
    }
  }

  @override
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  @override
  Future<void> setNewRoutePath(configuration) {
    _routeQueue._copyFrom(configuration);
    return SynchronousFuture(null);
  }
}

class RouterAction {
  RouterAction(
    NPage page,
    this.router, {
    Map<String, dynamic> params = const {},
    Map<String, dynamic>? extra,
    Object? groupId,
  }) : baseEntry = router.routerDelegate.createEntry(
         page,
         params: params,
         extra: extra,
         groupId: groupId,
       );

  final RouteQueueEntry baseEntry;
  final NRouter router;
  bool _used = false;

  void _ensureUnused() {
    if (_used) {
      throw StateError(
        'RouterAction can only be used once; create a new action for each '
        'navigation.',
      );
    }
    _used = true;
  }

  RouteQueueEntry go() {
    _ensureUnused();
    return router.routerDelegate._run(baseEntry);
  }

  RouteQueueEntry goUntil(UntilFn test) {
    _ensureUnused();
    router.routerDelegate.popUntil(test);
    return router.routerDelegate._run(baseEntry);
  }

  /// Pushes this action's page and removes the entries on top of the stack
  /// until [test] returns true for an entry (that entry stays, along with
  /// everything below it). If [test] never returns true, all entries are
  /// removed. Like [go], the pushed entry's `popped` completes when it leaves.
  RouteQueueEntry pushAndRemoveUntil(EntryFn test) {
    _ensureUnused();
    return router.routerDelegate.pushAndRemoveUntil(baseEntry, test);
  }

  /// Pushes this action's page and removes every existing entry, making the
  /// pushed page the root (first) page of the stack.
  RouteQueueEntry goRemoveAll() {
    _ensureUnused();
    return router.routerDelegate.pushAndRemoveUntil(baseEntry, (_) => false);
  }

  RouteQueueEntry goReplacement({Object? result, bool animated = true}) {
    _ensureUnused();
    return router.routerDelegate._goReplacement(baseEntry, result, animated);
  }
}
