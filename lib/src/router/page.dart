part of 'router.dart';

typedef PageBuilder<S> = RouteQueueEntryPage<S> Function(RouteQueueEntry entry);
typedef RedirectBuilder = RouteQueueEntry Function(RouteQueueEntry entry);
typedef ErrorPageBuilder = RouteQueueEntry Function(
  String location,
  Map params,
  Map extra,
  Object? groupId,
);

/// ```dart
/// class JsonData {
///
///   // json: call `toJson`
///   String toJson() {
///     return '';
///   }
/// }
/// ```
var jsonDecodeCustom = jsonDecode;

typedef ToJsonFn = (dynamic Function(dynamic data)? toJson,);

abstract interface class NRouterJsonTransfrom {
  dynamic toJson();

  static final _toJsonFns = <Type, ToJsonFn>{};

  static ToJsonFn? get<T>([Type? t]) {
    return _toJsonFns[t ?? T];
  }

  static void putToJsonFn<T>(ToJsonFn fn, [Type? t]) {
    _toJsonFns[t ?? T] = fn;
  }

  static void removeToJsonFn<T>([Type? t]) {
    _toJsonFns.remove(t ?? T);
  }

  static bool shouldTransfrom(dynamic data) {
    return shouldTransform(data);
  }

  static bool shouldTransform(dynamic data) {
    return switch (data) {
      NRouterJsonTransfrom _ || Enum _ => true,
      Map map => map.values.any(shouldTransfrom),
      List list => list.any(shouldTransfrom),
      _ => _toJsonFns.containsKey(data.runtimeType),
    };
  }

  static dynamic encode(dynamic data) {
    switch (data) {
      case NRouterJsonTransfrom value:
        return value.toJson();
      case Enum value:
        return value.index;
      case Map map:
        return encodeMap(map);
      case List list:
        return encodeList(list);
      default:
        final fn = get(data.runtimeType);
        if (fn != null) {
          data = fn.$1?.call(data) ?? data.toJson();
        }
        return data;
    }
  }

  static Map<T, dynamic> encodeMap<T>(Map<T, dynamic> data) {
    // if (!shouldTransfrom(data)) return data;
    return data.map((key, value) => MapEntry(key, encode(value)));
  }

  static List<dynamic> encodeList(List<dynamic> data) {
    // if (!shouldTransfrom(data)) return data;
    return data.map(encode).toList();
  }
}

/// Alias of [NRouterJsonTransfrom] with the original spelling fixed.
typedef NRouterJsonTransform = NRouterJsonTransfrom;

class NPageMain extends NPage {
  NPageMain({
    this.relative = true,
    super.path,
    super.pages,
    required super.pageBuilder,
    super.redirectBuilder,
    this.errorPageBuilder,
  }) {
    NPage._fullPathToRegExg(this);
    _index = 0;
    _depth = 0;
    resolveFullPath(this, relative, 1);
  }

  static void resolveFullPath(NPage current, bool relative, int index) {
    _resolveFullPath(current, relative, [index]);
  }

  static int _resolveFullPath(NPage current, bool relative, List<int> cursor) {
    current._depth ??= 0;
    for (var page in current.pages) {
      String name = page.path;
      if (relative) {
        var parentPath = current.fullPath;

        if (parentPath == '/') {
          parentPath = '';
        }
        if (!name.startsWith('/')) {
          name = '/$name';
        }

        name = '$parentPath$name';
      }

      page._fullPath = name;
      page._index = cursor[0]++;
      page._depth = current._depth! + 1;
      NPage._fullPathToRegExg(page);

      _resolveFullPath(page, relative, cursor);
    }
    return cursor[0];
  }

  final ErrorPageBuilder? errorPageBuilder;

  RouteQueueEntry errorBuild(
    String location,
    Map params,
    Map extra,
    Object? groupId,
  ) {
    if (errorPageBuilder != null) {
      return errorPageBuilder!(location, params, extra, groupId);
    }
    return RouteQueueEntry.error(
      path: location,
      params: params,
      queryParams: extra,
      groupId: groupId,
    );
  }

  final bool relative;

  NPage? getPageFromLocation(
    String location, [
    Map<String, dynamic>? params,
    Map<String, dynamic>? keys,
  ]) {
    return NPage.resolve(this, location, params, keys);
  }
}

mixin RouteQueueEntryPage<T> on Page<T> {
  RouteQueueEntry get entry;
  Duration get transitionDuration => const Duration(milliseconds: 500);

  @override
  PopInvokedWithResultCallback<T> get onPopInvoked => _popInvoked;

  void _popInvoked(bool didPop, T? result) {
    if (!didPop) return;
    entry._removeCurrent(result: result);
  }
}

class NRouterPage<T> extends MaterialPage<T> with RouteQueueEntryPage {
  const NRouterPage({
    required this.entry,
    required super.child,
    super.maintainState,
    super.fullscreenDialog,
    super.allowSnapshotting,
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
    this.transitionDuration = const .new(milliseconds: 500),
  });

  @override
  final RouteQueueEntry entry;

  @override
  String? get name => entry.path;

  @override
  final Duration transitionDuration;

  @override
  Route<T> createRoute(BuildContext context) {
    return _NRouterPageRoute(page: this, allowSnapshotting: allowSnapshotting);
  }

  static Widget wrap(
    BuildContext context,
    RouteQueueEntry entry,
    Widget child,
    ModalRoute route,
  ) {
    // The scope lets the subtree find the entry and its route without walking up
    // to `ModalRoute`. A read inside the page mounts the element that made it,
    // so a page's providers live exactly as long as the page's elements do.
    child = RouteQueueEntryScope(
      entry: entry,
      route: route,
      child: ProviderContainer(groupId: entry.groupId, child: child),
    );
    if (entry.isErrorEntry) return child;

    final bucket = RouteRestorable.maybeOf(context)?.bucket;
    if (bucket == null) return child;

    return UnmanagedRestorationScope(
      bucket: bucket,
      child: RestorationScope(restorationId: entry.restorationId, child: child),
    );
  }
}

final class RouteQueueEntryScope extends InheritedWidget {
  const new({
    super.key,
    required this.entry,
    required super.child,
    required this.route,
  });
  final RouteQueueEntry entry;
  final ModalRoute route;

  static ModalRoute? of(BuildContext context) {
    return context.getInheritedWidgetOfExactType<RouteQueueEntryScope>()?.route;
  }

  static RouteQueueEntry? ofEntry(BuildContext context) {
    return context.getInheritedWidgetOfExactType<RouteQueueEntryScope>()?.entry;
  }

  @override
  bool updateShouldNotify(covariant RouteQueueEntryScope oldWidget) {
    return entry != oldWidget.entry || route != oldWidget.route;
  }
}

class _NRouterPageRoute<T> extends PageRoute<T>
    with MaterialRouteTransitionMixin<T> {
  _NRouterPageRoute({required NRouterPage<T> page, super.allowSnapshotting})
    : super(settings: page);

  NRouterPage<T> get _page => settings as NRouterPage<T>;

  @override
  Duration get transitionDuration => _page.transitionDuration;

  bool _waiting = false;
  bool _disposed = false;
  bool _wasOffstage = false;
  int _transitionToken = 0;

  bool get _deferTransition =>
      _page.entry.nPage.deferTransition ||
      _page.entry.transitionTasks.isNotEmpty;

  @override
  TickerFuture didPush() {
    if (!_deferTransition) return super.didPush();

    final token = ++_transitionToken;
    _waiting = true;
    _wasOffstage = false;
    _startDeferredPush(token);
    // The navigator can treat this push as settled right away; the route
    // itself still holds the transition at 0 until the deferred start.
    return TickerFuture.complete();
  }

  Future<void> _startDeferredPush(int token) async {
    // Frame 1 builds and lays out the page and lets it register transition
    // tasks from initState/build.
    await SchedulerBinding.instance.endOfFrame;
    if (!_canStart(token)) return;

    // HeroController keeps a route whose animation is still at 0 offstage for
    // its first frame and puts it back onstage in a post-frame callback. Wait
    // one more frame so the page is actually painted before the tasks are
    // awaited and the transition starts.
    if (_wasOffstage) {
      _wasOffstage = false;
      await SchedulerBinding.instance.endOfFrame;
      if (!_canStart(token)) return;
    }

    final tasks = _page.entry.transitionTasks;
    if (tasks.isNotEmpty) {
      final wait = Future.wait<void>(tasks).then<void>((_) {});
      final timeout = _page.entry.nPage.transitionTimeout;
      await (timeout > Duration.zero
          ? wait.timeout(timeout, onTimeout: () {})
          : wait);
      await SchedulerBinding.instance.endOfFrame;
    }
    if (!_canStart(token)) return;

    _waiting = false;
    super.didPush();
  }

  @override
  void changedInternalState() {
    if (offstage) _wasOffstage = true;
    super.changedInternalState();
  }

  bool _canStart(int token) {
    return !_disposed && _waiting && token == _transitionToken && isActive;
  }

  void _cancelDeferredPush() {
    _waiting = false;
    _transitionToken++;
  }

  /// A new route covered this one before its transition started: finish it
  /// immediately instead of animating a hidden route later.
  void _completeDeferredPush() {
    _cancelDeferredPush();
    final c = controller;
    if (c != null && !c.isCompleted) {
      c.value = c.upperBound;
    }
  }

  @override
  bool didPop(T? result) {
    _cancelDeferredPush();
    return super.didPop(result);
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    if (nextRoute != null && _waiting) {
      _completeDeferredPush();
    }
    super.didChangeNext(nextRoute);
  }

  @override
  void dispose() {
    _cancelDeferredPush();
    _disposed = true;
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    return NRouterPage.wrap(context, _page.entry, _page.child, this);
  }

  @override
  bool get maintainState => _page.maintainState;

  @override
  bool get fullscreenDialog => _page.fullscreenDialog;

  @override
  String get debugLabel => '${super.debugLabel}(${_page.name})';

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final v = animation.status != AnimationStatus.completed;
    child = IgnorePointer(ignoring: v, child: child);
    return super.buildTransitions(
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}

/// Route paths: literal segments, named parameters, and a query string:
///
/// path:     `/path/to/world`
///           `/user/:id/book/:bookId/path`
///           `/user?id=123&bookId=456`
class NPage {
  NPage({
    this.isPrimary = false,
    this.path = '/',
    this.pages = const [],
    required this.pageBuilder,
    this.useGroupId = false,
    this.redirectBuilder,
    this.deferTransition = false,
    this.transitionTimeout = const Duration(milliseconds: 500),
  });

  final bool isPrimary;
  final String path;
  final List<NPage> pages;
  final PageBuilder pageBuilder;

  final RedirectBuilder? redirectBuilder;

  /// When true, pushing this page keeps the transition at its start until the
  /// page's first frame has been rendered and every task registered with
  /// [RouteQueueEntry.holdTransition] during that first frame has settled.
  ///
  /// Transitions that are invisible at t=0 (the defaults for Material and
  /// Cupertino page transitions) show the previous page motionless while
  /// waiting.
  final bool deferTransition;

  /// Upper bound for waiting on tasks registered with
  /// [RouteQueueEntry.holdTransition]. The transition starts normally once the
  /// timeout expires.
  final Duration transitionTimeout;

  static final errorNPage = NPage(
    pageBuilder: (entry) {
      return NRouterPage(
        entry: entry,
        child: ColoredBox(
          color: Colors.white,
          child: Stack(
            children: [
              ErrorWidget.withDetails(message: 'error path: ${entry.path}'),
              Positioned(
                left: 8,
                top: 50,
                child: Material(
                  color: Colors.transparent,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.hardEdge,
                  child: InkWell(
                    onTap: () {
                      assert(entry.isTopPage);
                      entry.remove();
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Icon(
                        Icons.adaptive.arrow_back,
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  RouteQueueEntry redirect(RouteQueueEntry entry, {RedirectBuilder? builder}) {
    if (redirectBuilder == null) return builder?.call(entry) ?? entry;
    return redirectBuilder!(entry);
  }

  String? _fullPath;
  String get fullPath => _fullPath ?? path;

  int? _index;
  int get index => _index!;
  bool get isErrorPage => _index == null;

  /// Depth of the route in the tree: 0 for the root, 1 for its children, etc.
  int? _depth;
  int get depth => _depth!;

  NPage? getNPageFromIndex(int index) {
    if (_index == index) return this;
    for (var page in pages) {
      final nPage = page.getNPageFromIndex(index);
      if (nPage != null) return nPage;
    }
    return null;
  }

  bool contains(NPage page) {
    if (this == page) return true;
    for (var child in pages) {
      if (child.contains(page)) return true;
    }
    return false;
  }

  /// Matches the whole path (anchored with `^` and `$`).
  late final RegExp _pathFullExp;

  /// Matches from the start only; the end is not anchored.
  late final RegExp _pathStartExp;

  final _params = <String>[];

  final bool useGroupId;

  int _routeId = 0;
  int get historyCount => _routeId;

  int get _newRouteId => _routeId += 1;

  /// groupId token
  static final newGroupKey = Object();

  void resetId(int? old) {
    if (old == null) return;
    if (old > _routeId) {
      _routeId = old;
    }
  }

  static Object? ignoreToken(Object? groupId) {
    if (identical(groupId, newGroupKey)) {
      return null;
    }
    return groupId;
  }

  String getRestorationId(int id) {
    return 'n_router_$_index+$id';
  }

  String? getGroupId(int id) {
    if (!useGroupId) return null;
    return '$fullPath+$id';
  }

  /// Cached for external use.
  List<String>? _cache;
  List<String> get params => _cache ??= _params.toList(growable: false);

  static void _fullPathToRegExg(NPage current) {
    final pattern = pathToRegExp(current, current._params);
    current._pathFullExp = RegExp('$pattern\$', caseSensitive: false);
    current._pathStartExp = RegExp(pattern, caseSensitive: false);
  }

  late final List<Match> _matchs;
  static final _regM = RegExp(r':(\w+)');

  static String pathToRegExp(NPage page, List<String> parameters) {
    final path = page.fullPath;
    final allMatchs = _regM.allMatches(path).toList();
    page._matchs = allMatchs;
    parameters.clear();

    var start = 0;
    final buffer = StringBuffer();

    buffer.write('^');

    for (var m in allMatchs) {
      if (m.start > start) {
        buffer.write(RegExp.escape(path.substring(start, m.start)));
      }
      final name = m[1];
      buffer.write(r'([^/]+)');
      parameters.add('$name');
      start = m.end;
    }

    if (start < path.length) {
      buffer.write(RegExp.escape(path.substring(start)));
    }

    return buffer.toString();
  }

  String getUrl(Map<dynamic, dynamic> params, Map<dynamic, dynamic> extra) {
    final path = fullPath;
    var start = 0;
    final buffer = StringBuffer();

    int i = 0;
    for (var m in _matchs) {
      if (m.start > start) {
        buffer.write(path.substring(start, m.start));
      }
      final key = _params[i];
      final value = params[key];
      if (value == null) {
        throw ArgumentError.value(
          key,
          'params',
          'missing path parameter for "$fullPath"',
        );
      }

      final data = NRouterJsonTransfrom.encode(value);
      buffer.write(Uri.encodeComponent('$data'));
      start = m.end;
      i += 1;
    }

    if (start < path.length) {
      buffer.write(path.substring(start));
    }

    if (extra.isNotEmpty) {
      buffer.write('?');
      bool isFirst = true;
      for (var MapEntry(:key, :value) in extra.entries) {
        if (!isFirst) {
          buffer.write('&');
        } else {
          isFirst = false;
        }

        final data = NRouterJsonTransfrom.encode(value);

        buffer.write(
          '$key=${Uri.encodeQueryComponent(data == null ? '' : '$data')}',
        );
      }
    }

    return buffer.toString();
  }

  static NPage? resolve(
    NPageMain root,
    String location,
    Map<String, dynamic>? params,
    Map<String, dynamic>? keys,
  ) {
    return _resolve(root, location, root.relative, params, keys);
  }

  static NPage? _resolve(
    NPage current,
    String location,
    bool relative,
    Map<String, dynamic>? params,
    Map<String, dynamic>? keys,
  ) {
    final hasKeys = keys != null && keys.isNotEmpty;
    final pathEq = current.fullPath == location;

    if (pathEq && current._params.isEmpty) {
      return current;
    }

    /// Full match.
    var m = current._pathFullExp.firstMatch(location);
    if (m == null && hasKeys) {
      if (pathEq) {
        if (params != null) params.addAll(keys);
        return current;
      }

      final keysW = '/_' * current._params.length;
      final path = '$location$keysW';

      if (current._pathFullExp.hasMatch(path)) {
        if (params != null) params.addAll(keys);
        return current;
      }
    }

    if (m != null) {
      assert(current._params.length == m.groupCount);
      if (params != null) {
        final keys = current._params;
        for (var i = 0; i < keys.length; i += 1) {
          params[keys[i]] = _decodeParam(m[1 + i]!);
        }
      }
      return current;
    }

    // Relative paths don't need to match the end.
    //
    // note: absolute paths are unordered, so this optimization doesn't apply to them.
    if (relative && !current._pathStartExp.hasMatch(location)) {
      return null;
    }

    for (var page in current.pages) {
      final r = _resolve(page, location, relative, params, keys);
      if (r != null) return r;
    }
    return null;
  }

  /// Decodes percent-encoded path values captured from [Uri.path].
  /// A raw value that is not valid encoding is returned as-is.
  static String _decodeParam(String value) {
    if (!value.contains('%')) return value;
    try {
      return Uri.decodeComponent(value);
    } on ArgumentError {
      return value;
    }
  }

  @override
  String toString() {
    return '$fullPath; params:$_params';
  }
}
