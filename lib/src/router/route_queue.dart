part of 'router.dart';

class _RouteQueueObserver extends NavigatorObserver {
  _RouteQueueObserver(this.router);
  final NRouter router;

  Route? _topRoute;
  Route? get topRoute => _topRoute;

  /// Routes currently in the navigator history, bottom to top. Unlike the
  /// route queue this also contains pageless routes such as dialogs, bottom
  /// sheets and routes pushed directly with `Navigator.push`.
  final routes = <Route>[];

  @override
  void didPush(Route route, Route? previousRoute) {
    if (route.isCurrent) _topRoute = route;

    final index = previousRoute == null ? -1 : routes.indexOf(previousRoute);
    routes.insert(index < 0 ? routes.length : index + 1, route);
  }

  @override
  void didReplace({Route? newRoute, Route? oldRoute}) {
    // Replacing the top route hands the slot to newRoute; replacing a route in
    // the middle of the stack leaves the top alone.
    if (identical(oldRoute, _topRoute)) {
      _topRoute = newRoute;
    } else if (newRoute?.isCurrent ?? false) {
      _topRoute = newRoute;
    }

    final index = oldRoute == null ? -1 : routes.indexOf(oldRoute);
    if (newRoute == null) {
      if (oldRoute != null) routes.remove(oldRoute);
    } else if (index >= 0) {
      routes[index] = newRoute;
    } else {
      routes.add(newRoute);
    }
  }

  @override
  void didPop(Route route, Route? previousRoute) {
    // A pop removes the top route, so previousRoute becomes the new top. Popping
    // the last route leaves previousRoute null and the slot has to follow it:
    // keeping the popped route would hand out a disposed Route.
    if (identical(route, _topRoute) || (previousRoute?.isCurrent ?? false)) {
      _topRoute = previousRoute;
    }
    routes.remove(route);
  }

  @override
  void didRemove(Route route, Route? previousRoute) {
    // A remove can hit any position (pages are dropped from the middle of the
    // list), so only follow it when the route being removed is the top one.
    if (identical(route, _topRoute) || (previousRoute?.isCurrent ?? false)) {
      _topRoute = previousRoute;
    }
    routes.remove(route);
  }
}

class _RouteQueueRestoration
    extends RestorableProperty<List<RouteQueueEntry>?> {
  _RouteQueueRestoration(this.routeQueue) {
    routeQueue._addRestoration(this);
  }
  final RouteQueue routeQueue;

  @override
  List<RouteQueueEntry>? createDefaultValue() {
    return null;
  }

  @override
  List<RouteQueueEntry>? fromPrimitives(Object? data) {
    return routeQueue.fromPrimitives(data);
  }

  @override
  void initWithValue(List<RouteQueueEntry>? value) {
    return routeQueue.initWithValue(value);
  }

  @override
  Object? toPrimitives() {
    return routeQueue.toPrimitives();
  }

  @override
  void dispose() {
    routeQueue._removeRestoration(this);
    super.dispose();
  }
}

class RouteQueue with ChangeNotifier, _RouteQueueMixin {
  RouteQueue(this.delegate);
  final NRouterDelegate delegate;

  final _restorations = <_RouteQueueRestoration>[];

  void _addRestoration(_RouteQueueRestoration value) {
    _restorations.add(value);
  }

  void _removeRestoration(_RouteQueueRestoration value) {
    _restorations.remove(value);
  }

  List<Page>? _pages;
  List<Page> get pages => _pages ??= _newPages();

  List<Page> _newPages() {
    final list = <Page>[];
    RouteQueueEntry? r = _root;
    while (r != null) {
      final page = r._build();
      list.add(page);

      r = r._next;
    }
    return list;
  }

  // void _popRoute(Route route) {
  //   final entry = getEntry(route);

  //   if (entry != null) {
  //     entry._removeCurrent();
  //   }
  // }

  RouteQueueEntry? getEntry(Route route) {
    return switch (route.settings) {
      RouteQueueEntryPage page => page.entry,
      _ => null,
    };
  }

  void _copyFrom(RouteQueue other) {
    if (other == this) return;

    other.forEach((entry) {
      assert(!entry._disposed);
      entry._queue = this;
      return false;
    });

    forEach((current) {
      current._queue = null;
      current._pre = null;
      current._next = null;
      current._complete();
      return false;
    });

    _root = other._root;
    _current = other._current;
    _length = other._length;
    other._root = null;
    other._current = null;
    other._length = 0;

    refresh();
    _updateRouteInfo(true);
  }

  @override
  void insert(
    RouteQueueEntry entry, {
    RouteQueueEntry? after,
    bool update = true,
    bool replace = false,
  }) {
    super.insert(entry, after: after);
    if (update) {
      _updateRouteInfo(replace);
    }
  }

  @override
  void _remove(RouteQueueEntry entry, bool notify, bool update) {
    super._remove(entry, notify, update);
    if (update) _updateRouteInfo();
  }

  /// Removes the entries above [keep] (or every entry when [keep] is null)
  /// and inserts [newEntry] on top in a single update.
  void removeAboveAndInsert(RouteQueueEntry newEntry, RouteQueueEntry? keep) {
    while (_current != null && !identical(_current, keep)) {
      _current!._removeCurrent(refresh: false, update: false);
    }
    insert(newEntry);
  }
  // RouteQueueEntry? _removeUntil(UntilFn test, bool ignore) {
  //   final current = _current;
  //   RouteQueueEntry? entry = current;
  //   while (entry != null) {
  //     if (test(entry)) break;
  //     assert(ignore || entry != _root, 'no pages.\nroot page will be removed.');

  //     final pre = entry.pre;
  //     entry._removeCurrent(refresh: false);
  //     entry = pre;
  //   }
  //   if (entry != current) {
  //     refresh();
  //     return entry;
  //   }
  //   return null;
  // }

  RouteQueueEntry? _lastInfo;

  void _updateRouteInfo([bool replace = false]) {
    if (kIsWeb && delegate.updateLocation) {
      replace |= _lastInfo == null || _lastInfo!.eq(_current);

      // maybe: goUntil((entry) => false);
      if (_current == null) return;
      _lastInfo = _current;

      final state = toPrimitives();

      SystemNavigator.selectMultiEntryHistory();
      SystemNavigator.routeInformationUpdated(
        uri: Uri.tryParse(_current!.path),
        state: state,
        replace: replace,
      );
    }
  }

  @override
  void refresh() {
    _pages = _newPages();
    notifyListeners();
  }

  @override
  void _attach(RouteQueueEntry entry) {
    entry._queue = this;
  }

  @override
  void notifyListeners() {
    for (var e in _restorations) {
      e.notifyListeners();
    }
    super.notifyListeners();
  }

  RouteQueueEntry? getEntryFromId(int id) {
    RouteQueueEntry? entry;
    forEach((e) {
      if (e._id == id) {
        entry = e;
        return true;
      }
      return false;
    });
    return entry;
  }

  RouteQueueEntry? findByPageKey(ValueKey<String> pageKey) {
    RouteQueueEntry? entry;
    forEach((e) {
      if (e.pageKey == pageKey) {
        entry = e;
        return true;
      }
      return false;
    });
    return entry;
  }

  static RouteQueueEntry? getLast(Object? data, NRouterDelegate delegate) {
    try {
      if (data case {'list': [..., Map last]}) {
        if (RouteQueueEntry.canParse(last)) {
          return RouteQueueEntry.fromJson(last, delegate);
        }
      }
    } catch (_) {
      return null;
    }

    return null;
  }

  static RouteQueue? fromJson(Object? data, NRouterDelegate delegate) {
    try {
      switch (data) {
        case {'list': List listMap}:
          final routeQueue = RouteQueue(delegate);
          final list = fromListMap(listMap, routeQueue);
          routeQueue.initWithValue(list);
          return routeQueue;
      }
    } catch (_) {
      return null;
    }

    return null;
  }

  static List<RouteQueueEntry> fromListMap(List data, RouteQueue parent) {
    final list = <RouteQueueEntry>[];
    RouteQueueEntry? last;

    for (var item in data) {
      if (item is! Map) throw const RouteQueueFromJosnError();
      final current = RouteQueueEntry.fromJson(item, parent.delegate);

      last?._next = current;
      current
        .._queue = parent
        .._pre = last;
      last = current;
      list.add(current);
    }

    return list;
  }

  List<RouteQueueEntry>? fromPrimitives(Object? data) {
    try {
      switch (data) {
        case {'list': List listMap}:
          return fromListMap(listMap, this);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  void initWithValue(List<RouteQueueEntry>? value) {
    if (value != null && value.isNotEmpty) {
      forEach((current) {
        current
          .._queue = null
          .._pre = null
          .._next = null;
        current._complete();
        return false;
      });

      final root = value.first;
      final current = value.last;
      assert(root._queue == this && current._queue == this);
      _root = root;
      _current = current;
      _length = value.length;
      refresh();
    }
  }

  Map toPrimitives() {
    final list = <Map<String, dynamic>>[];
    RouteQueueEntry? r = _root;

    while (r != null) {
      if (!r.isErrorEntry) list.add(r.toJson());
      assert(r._next != null || r == _current);
      r = r._next;
    }

    return {'list': list};
  }
}

mixin _RouteQueueMixin {
  RouteQueueEntry? _root;
  RouteQueueEntry? _current;
  RouteQueueEntry? get root => _root;
  RouteQueueEntry? get current => _current;

  RouteQueueEntry? get pre => _current?._pre;
  RouteQueueEntry? get next => _current?._next;

  int _length = 0;
  int get length => _length;

  bool get isSingle => _root == _current && _root != null && _current != null;

  void forEach(EntryFn test, {bool reverse = false}) {
    RouteQueueEntry? current;

    if (reverse) {
      current = _current;
      while (current != null) {
        if (test(current)) return;
        current = current._pre;
      }
    } else {
      current = _root;
      while (current != null) {
        if (test(current)) return;
        current = current._next;
      }
    }
  }

  bool isCurrent(RouteQueueEntry entry) => entry._queue == this;

  void insert(RouteQueueEntry entry, {RouteQueueEntry? after}) {
    assert(after == null || after._queue == this);
    assert(entry.isAlone);
    assert(entry._queue == null || entry._queue == this);

    if (entry._disposed) return;

    if (after != null && after != _current) {
      _insert(after, entry);
    } else {
      if (_current != null) {
        _insert(_current!, entry);
      }
      _current = entry;
    }
    _attach(entry);
    _root ??= entry;
    _length += 1;
    refresh();
  }

  void _attach(RouteQueueEntry entry);

  void _remove(RouteQueueEntry entry, bool notify, bool update) {
    if (_root == entry) {
      assert(entry._pre == null);
      _root = entry._next;
    }
    if (_current == entry) {
      assert(entry._next == null);
      _current = entry._pre;
    }
    _length -= 1;
    assert(_length >= 0);
    if (notify) refresh();
  }

  bool removeFirst([dynamic result]) {
    if (_root == null) return false;
    _root!._removeCurrent(result: result);
    return true;
  }

  bool removeLast([dynamic result]) {
    if (_current == null) return false;
    _current!._removeCurrent(result: result);
    return true;
  }

  void _insert(RouteQueueEntry current, RouteQueueEntry entry) {
    assert(entry.isAlone);
    entry._next = current._next;
    entry._pre = current;
    current._next = entry;
  }

  void refresh();
}

class RouteQueueEntry with _RouteQueueEntryMixin implements LogPretty {
  RouteQueueEntry({
    this._path,
    required this.params,
    required this.nPage,
    required this._pageKey,
    Object? groupId,
    this.queryParams = const {},
  }) : _groupId = NPage.ignoreToken(groupId),
       _id = nPage._newRouteId;

  static int _errorKeySeq = 0;

  static RouteQueueEntry error({
    required String path,
    NPage? nPage,
    Map params = const {},
    Object? groupId,
    Map queryParams = const {},
    ValueKey<String>? pageKey,
  }) {
    return RouteQueueEntry._internal(
      path: path,
      nPage: nPage ?? NPage.errorNPage,
      params: params,
      queryParams: queryParams,
      groupId: groupId,
      pageKey: pageKey ?? ValueKey('errorPage+${_errorKeySeq++}'),
      id: -1,
    );
  }

  RouteQueueEntry._internal({
    this._path,
    required this.params,
    required this.nPage,
    this._groupId,
    required this._id,
    required this._pageKey,
    this.queryParams = const {},
  });

  final String? _path;
  String? _cachePath;

  String get path {
    if (_cachePath != null) return _cachePath!;

    return _cachePath = _path ?? nPage.getUrl(params, queryParams);
  }

  bool eq(RouteQueueEntry? other) {
    if (other == null) return false;
    if (identical(this, other)) return true;

    return path == other.path && pageKey == other.pageKey;
  }

  final NPage nPage;
  bool get isErrorEntry => nPage.isErrorPage;

  bool get isTopPage => _queue?._current == this;

  ValueKey<String> _pageKey;
  ValueKey<String> get pageKey => _pageKey;

  void replace(ValueKey<String> key) {
    assert(!attached);
    _pageKey = key;
  }

  /// `/path/to?user=foo` => {'user': 'foo'}
  final Map<dynamic, dynamic> queryParams;

  /// `/path/to/:user` => {'user': \<user\>}
  final Map<dynamic, dynamic> params;

  @override
  String get restorationId => nPage.getRestorationId(_id);

  final int _id;

  @override
  int get id => _id;

  final Object? _groupId;
  Object? _cacheGroupId;

  Object? get groupId {
    return _cacheGroupId ??= _groupId ?? nPage.getGroupId(_id);
  }

  static RouteQueueEntry? of(BuildContext context) {
    if (RouteQueueEntryScope.ofEntry(context) case var e?) {
      return e;
    }

    final route = ModalRoute.of(context);
    if (route == null) return null;
    final queue = RouteRestorable.maybeOf(context)?.delegate.routeQueue;

    return queue?.getEntry(route);
  }

  static Object? getGroup(BuildContext context) {
    final entry = RouteQueueEntry.of(context);
    return entry?.groupId;
  }

  RouteQueueEntryPage? _page;

  RouteQueueEntryPage? get page => _page;
  RouteQueueEntryPage _build() {
    return _page ??= nPage.pageBuilder(this);
  }

  RouteQueueEntry redirect({
    required Map<String, dynamic> params,
    required NPage page,
    Map<String, dynamic> queryParams = const {},
    Object? groupId,
  }) {
    assert(isAlone && !attached);
    _complete();

    return RouteQueueEntry(
      nPage: page,
      params: params,
      queryParams: queryParams,
      groupId: groupId,
      pageKey: _pageKey,
    );
  }

  RouteQueueEntry redirectEntry(RouteQueueEntry entry) {
    return entry.._pageKey = _pageKey;
  }

  static bool canParse(Map? json) {
    if (json case {
      'path': String? _,
      'params': Map _,
      'queryParams': Map _,
      'groupId': Object? _,
      'index': int _,
      'id': int _,
      'pageKey': String _,
    }) {
      return true;
    }

    return false;
  }

  static RouteQueueEntry fromJson(Map json, NRouterDelegate delegate) {
    if (json case {
      'path': String? path,
      'params': Map params,
      'queryParams': Map queryParams,
      'groupId': Object? groupId,
      'index': int index,
      'id': int id,
      'pageKey': String pageKey,
    }) {
      final root = delegate.rootPage;
      final route = root.getNPageFromIndex(index);
      if (route == null) {
        throw RouteQueueFromJosnError(data: json);
      }

      /// reset route id
      route.resetId(id);

      return RouteQueueEntry._internal(
        id: id,
        path: path,
        queryParams: queryParams,
        params: params,
        nPage: route,
        groupId: groupId,
        pageKey: ValueKey(pageKey),
      );
    }
    throw RouteQueueFromJosnError(data: json);
  }

  Map<String, dynamic> toJson({bool detail = false}) {
    var ps = NRouterJsonTransfrom.encodeMap(params);
    final qps = NRouterJsonTransfrom.encodeMap(queryParams);
    if (isErrorEntry) {
      return {'page': path, 'isErrorPage': true};
    }
    return {
      'path': detail ? path : _path,
      'id': _id,
      'index': nPage.index,
      'params': ps,
      'queryParams': qps,
      'groupId': _groupId,
      'pageKey': pageKey.value,
    };
  }

  @override
  (dynamic, int) logPretty(int level) {
    return (toJson(detail: true), level);
  }

  @override
  void _onRemove(RouteQueue root, bool refresh, bool update) {
    root._remove(this, refresh, update);
  }
}

mixin _RouteQueueEntryMixin {
  int get id;
  String get restorationId => 'n_router+$id';
  RouteQueue? _queue;

  RouteQueueEntry? _pre;
  RouteQueueEntry? _next;

  RouteQueueEntry? get pre => _pre;
  RouteQueueEntry? get next => _next;

  bool get isAlone => _pre == null && _next == null;
  bool get attached => _queue != null;

  final _transitionTasks = <Future<void>>[];

  /// Registers an async task that must settle before this entry's push
  /// transition starts.
  ///
  /// With [NPage.deferTransition] enabled, tasks registered while the page
  /// renders its first frame (for example from `initState`) are collected by
  /// `_NRouterPageRoute` before the transition animation begins. Tasks
  /// registered before the push (for example in a `pageBuilder` or on
  /// [RouterAction.baseEntry]) enable the deferral by themselves.
  ///
  /// Tasks registered after the push has started are ignored, as are task
  /// errors; both never block navigation. Waiting is bounded by
  /// [NPage.transitionTimeout].
  void holdTransition(Future<void> task) {
    // Attach the error handler right away so a task failing before the route
    // reads [transitionTasks] is not reported as an unhandled async error.
    _transitionTasks.add(task.then<void>((_) {}, onError: (_, _) {}));
  }

  List<Future<void>> get transitionTasks => _transitionTasks.isEmpty
      ? const <Future<void>>[]
      : List<Future<void>>.unmodifiable(_transitionTasks);

  Completer<dynamic>? _completer;
  dynamic _result;

  @Deprecated('use popped.')
  Future<dynamic> get future => popped;
  Future<dynamic> get popped {
    if (_completer case final completer?) return completer.future;
    if (_disposed) return Future<dynamic>.value(_result);
    return (_completer = Completer<dynamic>()).future;
  }

  bool get _isCompleted => _completer != null && _completer!.isCompleted;

  bool get isCompleted => _isCompleted || _disposed;

  bool get isActive => !isCompleted;

  @Deprecated('use isActive.')
  bool get isActived => isActive;

  bool _disposed = false;

  void remove([dynamic result]) {
    _removeCurrent(result: result);
  }

  void _onRemove(RouteQueue root, bool refresh, bool update);

  void _removeCurrent({
    dynamic result,
    bool refresh = true,
    bool update = true,
  }) {
    if (_disposed) return;

    final root = _queue;
    if (root == null) {
      /// Cancel immediately.
      _complete(result);
      return;
    }

    _pre?._next = _next;
    _next?._pre = _pre;
    _queue = null;
    _onRemove(root, refresh, update);
    _pre = null;
    _next = null;
    _complete(result);
  }

  void _complete([dynamic result]) {
    _disposed = true;
    _result = result;
    if (_completer != null && !_completer!.isCompleted) {
      _completer!.complete(result);
    }
  }
}

mixin RouteQueueEntryStateMixin<T extends StatefulWidget>
    on State<T>, RestorationMixin<T> {
  final _id = RestorableIntN(null);
  NRouter? get nRouter => null;

  RouteQueueEntry? _entry;
  RouteQueueEntry? get entry => _entry;

  set entry(RouteQueueEntry? value) {
    _entry = value;
    _id.value = _entry?._id;
    if (_entry != null) {
      _completed();
    }
  }

  @mustCallSuper
  void onRestoreEntry() {
    assert(_entry != null);
    _completed();
  }

  void _completed() {
    final cache = entry;
    if (cache == null) return;
    cache.popped.whenComplete(() {
      if (cache != entry) return;
      entry = null;
      whenComplete(cache);
    });
  }

  void whenComplete(RouteQueueEntry entry) {}

  String get nRouterRestorationId => '_route_queue_entry';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_id, nRouterRestorationId);
    final id = _id.value;
    final router = nRouter ?? NRouter.of(context);
    if (id != null) {
      final entry = router.getEntryFromId(id);
      if (entry != null) {
        _entry = entry;
        onRestoreEntry();
      }
    }
  }
}

class RouteQueueFromJosnError implements Exception {
  const RouteQueueFromJosnError({this.data});

  final Map? data;

  @override
  String toString() {
    return 'RouteQueueFromJosnError: $data';
  }
}

/// Alias of [RouteQueueFromJosnError] with the original spelling fixed.
typedef RouteQueueFromJsonError = RouteQueueFromJosnError;
