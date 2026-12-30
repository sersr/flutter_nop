# router

A queue-based router for Flutter: routes declare a page tree, the current page
stack lives in a `RouteQueue`, and a `RouterConfig` (`NRouter`) renders that
queue into a `Navigator`. Navigation is done by pushing/popping entries rather
than named routes, so every page has an entry with a result future and a stable
`pageKey`.

The router lives in `lib/src/router/`; import it with
`package:flutter_nop/router.dart`.

| Piece | File | Responsibility |
| --- | --- | --- |
| `NRouter` | `router.dart` | the `RouterConfig` entry point and navigation facade |
| `NRouterDelegate` / `RouteRestorable` | `delegate.dart` | owns the queue, builds the `Navigator`, restores state and handles browser/back events |
| `NPage` / `NPageMain` | `page.dart` | route tree: paths, path params, page builders, redirects, error builder |
| `RouteQueue` | `route_queue.dart` | the linked list of `RouteQueueEntry` plus page/JSON conversion |
| `RouteQueueEntry` | `route_queue.dart` | one page in the stack: path, params, query, key, id, `popped` future |
| `RouteQueueEntryStateMixin` | `route_queue.dart` | restores/hooks an entry from a page `State` |
| `RouteQueueEntryScope` | `page.dart` | inherited scope exposing the entry and its `ModalRoute` to the page subtree |
| `NRouterPage` / `RouteQueueEntryPage` | `page.dart` | default page class and page mixin that removes its entry when popped |
| `NRouterJsonTransfrom` | `page.dart` | encodes/decodes non-primitive route values |

Contents: [1 model](#1-model) · [2 route tree](#2-route-tree) ·
[3 creating the router](#3-creating-the-router) · [4 navigating](#4-navigating) ·
[5 results and entry lifecycle](#5-results-and-entry-lifecycle) ·
[6 params and query](#6-params-and-query) · [7 redirects and errors](#7-redirects-and-errors) ·
[8 restoration and web location](#8-restoration-and-web-location) ·
[9 custom pages](#9-custom-pages) · [10 full example](#10-full-example) ·
[11 gotchas](#11-gotchas)

## 1. Model

- A **route** (`NPage`) is a declaration: path, optional child routes, a
  `pageBuilder`, optional `redirectBuilder`, optional `errorPageBuilder` (root
  only). Routes are matched by path, longest structure wins.
- The **queue** (`RouteQueue`) is the live stack of `RouteQueueEntry`, from
  root to current. It is a `ChangeNotifier`; the `Navigator` pages list is
  derived from it.
- An **entry** (`RouteQueueEntry`) is one pushed page. It carries the matched
  `NPage`, the path params, query params, a `groupId`, a unique `pageKey`, a
  per-route incrementing `id` (used for restoration) and a `popped` future that
  completes with the pop/replacement result.
- The `Navigator` is declared with `pages: routeQueue.pages`; popping a page
  through the framework (`PopScope`, back button, swipe) calls the page's
  `onPopInvoked`, which removes the entry from the queue. The queue is the
  single source of truth.

## 2. Route tree

Hand-written tree:

```dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nop/router.dart';

RouteQueueEntryPage buildPage(RouteQueueEntry entry, Widget child) {
  return NRouterPage(key: entry.pageKey, entry: entry, child: child);
}

final homePage = NPage(
  path: 'home',
  pageBuilder: (entry) => buildPage(entry, const HomePage()),
);

final detailPage = NPage(
  path: 'detail/:id',
  pageBuilder: (entry) {
    return buildPage(entry, DetailPage(id: entry.params['id'] as String));
  },
);

final rootPage = NPageMain(
  path: '/',
  pageBuilder: (entry) => buildPage(entry, const HomePage()),
  pages: [
    NPage(path: 'home', pageBuilder: (entry) => buildPage(entry, const HomePage())),
    NPage(
      path: 'detail/:id',
      pageBuilder: (entry) =>
          buildPage(entry, DetailPage(id: entry.params['id'] as String)),
    ),
  ],
);
```

Rules:

- Child paths are joined with the parent path (`relative: true`, the default):
  `'detail/:id'` under root `/` becomes `/detail/:id`; under `/shop` it
  becomes `/shop/detail/:id`. A leading `/` on a child does not escape the
  parent; pass `relative: false` to `NPageMain` to use every `path` as-is.
- Path segments `:name` match one non-empty path segment (anything except `/`)
  and are percent-decoded into `entry.params[name]`. Literal segments are
  escaped, so dots and hyphens are fine; matching is case-insensitive.
- The route tree must be complete before `NRouter` is created: full paths,
  regexes and the tree-order `index` are assigned in the `NPageMain`
  constructor. The `index` is what restoration/history stores, so changing the
  tree order invalidates old persisted entries (they are ignored safely — see
  [§8](#8-restoration-and-web-location)).
- `NPage.fullPath`, `NPage.params` (param names), `NPage.index` (unique
  pre-order index across the tree, used as restoration key) and `NPage.depth`
  (0 for the root, parent depth + 1 for children) are available after
  construction. `NPageMain.getPageFromLocation(location, params)` resolves a
  path directly for tests or custom logic.

### Generated routes

`nop_gen` turns `@RouterMain` / `@RouterPage` declarations into an `NPageMain`,
one `NPage` per page, an `NRouter` getter and a `NavRoutes` class of
`RouterAction` factories:

```dart
// router.dart
import 'package:flutter_nop/router.dart';
import 'package:nop/nop.dart';

part 'router.g.dart';

@RouterMain(
  restorationId: 'app',
  page: HomePage,
  pages: [
    RouterPage(name: 'detail', page: DetailPage, requiredGroupId: true),
    RouterPage(name: 'settings', page: SettingsPage, requiredGroupId: true),
  ],
)
NRouter get appRouter => Routes.router;

// main.dart
Routes.init(); // generated: creates NRouter + pages
final router = Routes.router;
```

`Routes.init` caches the instance; pass `newInstance: true` (and flush old
state) when tests need a fresh router. `RouterPage(requiredGroupId: true)`
generates `NPage(useGroupId: true)` and makes `groupId` a required parameter on
the generated `NavRoutes` method: pass `NPage.newGroupKey` for a per-entry
group or an existing `entry.groupId` to share a group.
`NavRoutes.detail(id: '42', groupId: NPage.newGroupKey).go()` pushes the
generated page.

## 3. Creating the router

```dart
final router = NRouter(
  rootPage: rootPage,          // the NPageMain
  restorationId: 'app',        // optional, enables state restoration
  params: const {},            // params for the initial root entry
  extra: null,                 // initial query params
  groupId: null,               // initial group id
  observers: const [],         // extra NavigatorObservers
  updateLocation: false,       // sync browser URL/history on web
);

MaterialApp.router(
  restorationScopeId: 'root',
  routerConfig: router,
);
```

Or, without `routerConfig`:

```dart
MaterialApp(
  builder: (context, child) => router.build(context),
);
```

`NRouter` implements `RouterConfig<RouteQueue>`. Its
`routeInformationParser` and `routeInformationProvider` are deliberately
`null`; on web the router updates and reads the browser location itself when
`updateLocation` is enabled (see [§8](#8-restoration-and-web-location)).

Construction has side effects: it initializes the Flutter binding, restores a
saved queue or resolves the platform `defaultRouteName`, and inserts the root
entry. Construct it once (the generated `Routes.init` does this); in tests mark
each test with `newInstance: true` or create a fresh `NRouter`.

Back button / system pop:

```dart
final dispatcher = router.backButtonDispatcher; // RootBackButtonDispatcher
// NRouter.maybePop() forwards to Navigator.maybePop and does not pop the root.
```

`RouteRestorableState` also listens to `WidgetsBindingObserver.didPopRoute`
and forwards it to `router.maybePop()`.

## 4. Navigating

All push methods return the new `RouteQueueEntry`.

| call | does |
| --- | --- |
| `router.go(location, params:, extra:, groupId:)` | parse `location`, match the route, push an entry |
| `router.goPage(page, params:, extra:, groupId:)` | push a known `NPage` without parsing a string |
| `router.goReplacement(location, ..., result:, animated: true)` | replace the current entry with a new one |
| `router.goPageReplacement(page, ..., result:, animated: true)` | same, from an `NPage` |
| `router.goUntil(location, until)` | pop with `popUntil(until)`, then `go(location)` |
| `router.goPageUntil(page, until, ...)` | pop with `popUntil(until)`, then `goPage(page, ...)` |
| `router.pop([result])` | pop the top route, completing its `popped` with `result` |
| `router.maybePop([result])` | pop only if possible (root is left alone) |
| `router.popUntil(until)` | pop until `until(entry, route)` returns `true` |
| `router.popUntilWithResult(until, result)` | pop until `true`, delivering `result` to the last popped route |
| `router.canPop()` | whether a back navigation is possible |
| `entry.remove([result])` | remove this entry from anywhere in the stack |
| `router.removeCurrent(context, [result])` | remove the entry owning `context` |

`UntilFn` is `bool Function(RouteQueueEntry? entry, Route route)`. It matches
`Navigator.popUntil` semantics: popping **stops at the first route where the
predicate returns `true`**, and that route stays. `entry` is `null` for routes
that were not created from a queue entry (for example a framework dialog or
bottom sheet).

```dart
final entry = router.go('/detail/42?tab=info');
// later
final result = await entry.popped;
```

Pass path params either in the location or through `params`; missing `:param`
slots can be filled from `params` without putting them in the location:

```dart
router.go('/detail', params: {'id': '42'}, extra: {'tab': 'info'});
// entry.path == '/detail/42?tab=info'
```

Replacement:

```dart
final old = RouteQueueEntry.of(context);
final entry = router.goReplacement('/settings', result: 'closed');
// old.popped completes with 'closed'; entry.popped completes when entry leaves.

Navigation after the next entry is ready:
await router.goPageReplacement(newPage, result: result);
```

`animated: false` reuses the replaced entry's `pageKey` so the `Navigator`
updates the page in place instead of animating a transition.

`goUntil` example (close pages up to home, then push home):

```dart
router.goUntil('/home', (entry, route) {
  // keep the first route whose page is home
  return entry?.nPage.fullPath == '/home';
});
```

### RouterAction

Generated `NavRoutes` methods return a `RouterAction`, which owns one
pre-created entry:

```dart
final action = NavRoutes.detail(id: '42', groupId: NPage.newGroupKey);
final entry = action.go();
// action.goReplacement(result: 'replaced');
// action.goUntil((entry, route) => entry?.nPage.fullPath == '/home');
// action.pushAndRemoveUntil((entry) => entry.nPage.fullPath == '/home');
// action.goRemoveAll();
```

A `RouterAction` is single-use: calling `go` / `goUntil` / `goReplacement` /
`pushAndRemoveUntil` / `goRemoveAll` a second time throws `StateError`. Create a
new action for every navigation.

`pushAndRemoveUntil(EntryFn test)` behaves like
`Navigator.pushAndRemoveUntil`: it pushes the action's page and removes entries
from the top while `test(entry)` returns `false`, stopping at the first entry
where it returns `true` (that entry stays along with everything below it). If
`test` never returns `true`, every entry is removed. The queue is updated in a
single step, so the old entries complete in the same frame.

Unlike `goUntil`, `pushAndRemoveUntil` works on the route queue rather than
`Navigator.popUntil`. Pageless routes that are above the kept page — dialogs,
bottom sheets, or routes pushed directly with `Navigator.push` — are removed as
well; pageless routes attached to pages below the kept one are left untouched.
When every entry is removed, all pageless routes are removed too.

`goRemoveAll()` is shorthand for `pushAndRemoveUntil((_) => false)`: it removes
every existing entry and makes the pushed page the root (first) page of the
stack:

```dart
// e.g. after signing in: clear login/splash pages and make home the root
NavRoutes.homePage().goRemoveAll();
```

### Deferred transitions

Set `deferTransition: true` on an `NPage` (generated with
`RouterPage(deferTransition: true)`) to hold the push transition at its start
until the page's first frame has been rendered and its page-scoped init work
has settled:

```dart
final detailPage = NPage(
  path: 'detail/:id',
  deferTransition: true,
  pageBuilder: (entry) => NRouterPage(
    key: entry.pageKey,
    entry: entry,
    child: const DetailPage(),
  ),
);

class _DetailPageState extends State<DetailPage> {
  @override
  void initState() {
    super.initState();
    // Registers a task during the page's first frame.
    RouteQueueEntry.of(context)?.holdTransition(_load());
  }

  Future<void> _load() async {
    await controller.load();
  }
}
```

While waiting, the route's animation stays at 0: the new page has been built,
laid out and painted, the previous page remains motionless, and Material /
Cupertino transitions are still invisible at t=0. Once the first frame ends
and every `holdTransition` task settles (or `NPage.transitionTimeout`, 200 ms
by default, expires), the transition plays normally from 0. Task errors are
ignored and late registrations are ignored, so waiting never blocks or breaks
navigation.

A task registered before the push (for example in a `pageBuilder` or on
`RouterAction.baseEntry.holdTransition(task)`) enables the deferral without
`deferTransition`. The same frame is skipped if the page is popped, removed or
covered by another route while waiting. Custom pages that do not use
`NRouterPage` do not get this behavior.

## 5. Results and entry lifecycle

- `entry.popped` completes when the entry is popped, removed or replaced. If
  you access it after completion it still returns the stored result
  (`Future.value(result)`), so it never hangs.
- `entry.remove([result])` works before the entry is inserted too: if it was
  scheduled by a `go()` called during build, removal cancels the pending
  insertion and completes `popped` with `result`.
- `entry.isActive` (`!isCompleted`) tells whether the entry can still be
  removed. `entry.isCompleted` is true after removal/redirect.
- `entry.isTopPage` is true when the entry is the current queue tail.
- `entry.path` is the location (computed with `getUrl` when the entry was
  created from a page); `entry.params` are path params and
  `entry.queryParams` are query params.
- `entry.groupId` returns the explicit group id, or when the route sets
  `useGroupId: true` (generated via `RouterPage(requiredGroupId: true)`) a
  per-entry default made from the route path and entry id. Passing
  `groupId: NPage.newGroupKey` resolves to that per-entry default (the token
  itself is not stored); pass another entry's `groupId` to share a group.
- `RouteQueueEntry.getGroup(context)` and `NRouter.getGroup(context)` return
  the current route entry's `groupId`.
- A redirected entry is completed; the returned entry is the redirected one.

`RouteQueueEntry.of(context)` finds the current page's entry without walking
to `ModalRoute` (it uses `RouteQueueEntryScope` installed by
`NRouterPage.wrap`). It returns `null` outside a router page.

```dart
final entry = RouteQueueEntry.of(context);
entry?.groupId;
final route = RouteQueueEntryScope.of(context); // the ModalRoute
```

## 6. Params and query

Path params are always strings when parsed from a location and are
percent-decoded. Query params parsed from a key=value location are strings as
well; query values passed through `extra:` keep their Dart type (for example
`int` or an object) until the entry is serialized for history/restoration.

`entry.path` / `NPage.getUrl(params, extra)` encode path params with
`Uri.encodeComponent` and query values with `Uri.encodeQueryComponent`, so
spaces, `/`, `?`, `&` and non-ASCII characters round-trip:

```dart
page.getUrl({'id': '张三 a-b'}, {'tab': 'all items'});
// /detail/%E5%BC%A0%E4%B8%89%20a-b?tab=all+items
```

A missing path parameter throws `ArgumentError` instead of writing `null` into
the path.

### Non-primitive values (generated pages)

Generated page builders decode non-`String` constructor parameters:

- `int` / `double` / `bool` / collections are decoded with `jsonDecodeCustom`
  (default `dart:convert`'s `jsonDecode`) when the value is still a string;
- an `Enum` is looked up by index;
- a type with `fromJson` or `@Param(fromJson: ...)` calls that function;
- an object type implementing `NRouterJsonTransfrom` is encoded with its
  `toJson()`; a `toJson`-only type can also be registered with
  `NRouterJsonTransfrom.putToJsonFn<T>((data) => ...)` (`NRouterJsonTransform`
  is an alias of the misspelled class name).

```dart
class Money implements NRouterJsonTransfrom {
  const Money(this.value);
  final int value;

  @override
  String toJson() => '$value';
}
```

When a value is passed directly with `goPage(..., params: ...)`, its Dart type
is preserved and the generated builder skips decoding. Values coming from a
URL or from history state are strings/JSON and go through the decoding above.
`jsonDecodeCustom` is a global hook you can replace for custom decoding.

## 7. Redirects and errors

`redirectBuilder` runs before an entry is inserted:

```dart
RouteQueueEntry redirectDetail(RouteQueueEntry entry) {
  if (entry.params['id'] == 'old') {
    return entry.redirect(
      page: newDetailPage,
      params: {'id': 'new'},
      queryParams: entry.queryParams,
      groupId: entry.groupId,
    );
  }
  return entry;
}

final detailPage = NPage(
  path: 'detail/:id',
  redirectBuilder: redirectDetail,
  pageBuilder: ...,
);
```

- `entry.redirect(...)` returns a new entry with the same `pageKey` and a
  fresh route id and completes the old entry. `entry.redirectEntry(other)`
  stamps the old `pageKey` onto an already created entry.
- `NPageMain.redirectBuilder` is the fallback for pages without their own
  `redirectBuilder`.
- A built-in matched route is required; an unknown location goes to the error
  page. `router.isValid(location)` checks the path without pushing, and an
  invalid `Uri` is also treated as an error location instead of throwing.
- The error page comes from `NPageMain.errorPageBuilder` (returning a
  `RouteQueueEntry`, usually via `RouteQueueEntry.error`) or the built-in
  `NPage.errorNPage` (a white `ErrorWidget` with a back button). Error entries
  get a unique `pageKey` per call, have `entry.isErrorEntry == true` and are
  left out of history/restoration snapshots.

```dart
final root = NPageMain(
  path: '/',
  pageBuilder: ...,
  errorPageBuilder: (location, params, extra, groupId) {
    return RouteQueueEntry.error(
      path: location,
      params: params,
      queryParams: extra,
      groupId: groupId,
    );
  },
);
```

## 8. Restoration and web location

### State restoration

`RouteRestorable` wraps the navigator in a restoration scope and registers a
`RestorableProperty` for the queue under the `NRouter`'s `restorationId`.
`RouteQueueEntryStateMixin` lets a page `State` restore its entry by id and be
notified when the entry completes:

```dart
class DetailState extends State<DetailPage>
    with RestorationMixin, RouteQueueEntryStateMixin {
  @override
  String get restorationId => 'detail';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    entry = RouteQueueEntry.of(context); // starts the popped hook
  }

  @override
  void whenComplete(RouteQueueEntry entry) {
    // entry.popped completed (or the entry was restored and later popped)
  }
}
```

Entries are serialized as `path`, `id`, tree `index`, `params`, `queryParams`,
`groupId` and `pageKey`. Restoring a snapshot whose route `index` no longer
exists (for example after reordering the route tree) is ignored rather than
throwing; the router falls back to the initial route. Error entries are not
serialized.

### Web location (`updateLocation: true`)

On web only, with `updateLocation: true`:

- every queue update reports the current location and the serialized queue to
  `SystemNavigator.routeInformationUpdated` (through `SystemNavigator`'s
  multi-entry history mode), storing the full stack in `history.state`;
- reloading the page restores the queue from `history.state`
  (`history_state_web.dart`) before falling back to the platform route name;
- browser back/forward (and direct URL entries) arrive via
  `didPushRouteInformation`. An entry whose `pageKey` already exists in the
  stack pops back to that entry (this also handles multi-step history jumps);
  an entry that was popped is parsed from `history.state` and pushed again; a
  location with no state is matched from the URL path and query.

On non-web platforms `history_state_stub.dart` returns `null` and the location
reporting is skipped, so `updateLocation` has no effect there (use
`defaultRouteName` deep links or drive navigation from app state).

```dart
final router = NRouter(
  rootPage: rootPage,
  restorationId: 'app',
  updateLocation: true, // enable browser URL/history sync on web
);
```

When `updateLocation` is false (the default) the router never touches the
browser location or URL.

## 9. Custom pages

`NRouterPage` is the standard page: it creates a
`PageRoute` with material transitions and wraps the child in
`RouteQueueEntryScope` plus the restoration bucket. It ignores pointer input
while its transition animation is running.

For a custom route (for example a bottom sheet), implement a `Page<T>` with
`RouteQueueEntryPage`. The mixin supplies `transitionDuration` and forwards
`onPopInvoked` to remove the entry from the queue, and `entry` supplies the
page key used by the generated builder:

```dart
class SheetPage<T> extends Page<T> with RouteQueueEntryPage {
  SheetPage({required this.entry, required this.builder});

  @override
  final RouteQueueEntry entry;
  final Route<T> Function(Page<T> settings) builder;

  @override
  Route<T> createRoute(BuildContext context) => builder(this);
}

final sheetPage = NPage(
  path: 'sheet',
  pageBuilder: (entry) {
    return SheetPage(
      entry: entry,
      builder: (settings) => ModalBottomSheetRoute(
        settings: settings,
        builder: (_) => const MySheet(),
      ),
    );
  },
);
```

The page must pass `key: entry.pageKey` somewhere in its page settings chain
(`ModalBottomSheetRoute(settings: settings)` forwards the `Page` here) so the
`Navigator` keeps identity stable across queue refreshes. Generated code
provides this automatically for `NRouterPage`; a custom `pageBuilder`
should either use `NRouterPage(key: entry.pageKey, entry: entry, ...)`
or create a page whose `key` is `entry.pageKey`.

## 10. Full example

```dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nop/router.dart';

void main() {
  runApp(const DemoApp());
}

final appRoutes = NPageMain(
  path: '/',
  pageBuilder: (entry) => NRouterPage(
    key: entry.pageKey,
    entry: entry,
    child: const HomePage(),
  ),
  pages: [
    NPage(
      path: 'detail/:id',
      pageBuilder: (entry) => NRouterPage(
        key: entry.pageKey,
        entry: entry,
        child: DetailPage(id: entry.params['id'] as String),
      ),
    ),
    NPage(
      path: 'settings',
      pageBuilder: (entry) => NRouterPage(
        key: entry.pageKey,
        entry: entry,
        child: const SettingsPage(),
      ),
    ),
  ],
);

final router = NRouter(
  rootPage: appRoutes,
  restorationId: 'demo',
  updateLocation: true,
);

class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      restorationScopeId: 'root',
      routerConfig: router,
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () async {
                final entry = router.go('/detail/42', extra: {'tab': 'info'});
                final result = await entry.popped;
                debugPrint('detail closed: $result');
              },
              child: const Text('open detail 42'),
            ),
            TextButton(
              onPressed: () => router.goPage(settingsPage, groupId: NPage.newGroupKey),
              child: const Text('open settings'),
            ),
          ],
        ),
      ),
    );
  }
}

final settingsPage = NPage(
  path: 'settings',
  pageBuilder: (entry) => NRouterPage(
    key: entry.pageKey,
    entry: entry,
    child: const SettingsPage(),
  ),
);

class DetailPage extends StatelessWidget {
  const DetailPage({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context) {
    final entry = RouteQueueEntry.of(context);
    return Scaffold(
      appBar: AppBar(title: Text('detail $id')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('query: ${entry?.queryParams}'),
            TextButton(
              onPressed: () => router.pop('back from $id'),
              child: const Text('pop with result'),
            ),
            TextButton(
              onPressed: () => router.goReplacement('/settings', result: 'replaced'),
              child: const Text('replace with settings'),
            ),
          ],
        ),
      ),
    );
  }
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('settings')),
      body: Center(
        child: TextButton(
          onPressed: () => router.pop('saved'),
          child: const Text('done'),
        ),
      ),
    );
  }
}
```

## 11. Gotchas

- **An `NPage` tree is built once.** Paths, regexes and tree-order `index`
  values are computed in the `NPageMain` constructor. Build the tree once,
  before creating `NRouter`; rebuilding the tree on every `runApp` or
  `Routes.init(newInstance: true)` with a different tree makes persisted
  restoration indeces stale (old entries are dropped safely).
- **Route matching is case-insensitive.** Literal segments are escaped, but
  the regex is created with `caseSensitive: false`.
- **Path params are single non-empty segments.** They cannot contain a raw
  `/`; encode `/` as `%2F`. Empty segments (including a trailing `/`) do not
  match a `:param`.
- **A missing path parameter throws `ArgumentError`** in `getUrl`, which also
  happens when `entry.path` is first computed for an entry created with
  missing params.
- **`go()` during build is deferred.** If called while the framework is in
  `SchedulerPhase.persistentCallbacks`, the entry is inserted in a post-frame
  callback. The returned entry is unattached until then; `entry.remove()`
  cancels it. The same deferral applies to replacement navigation.
- **Entries and `RouterAction`s are single-use.** After an entry is removed,
  redirected or replaced it cannot be reinserted; `popped` stays readable and
  returns the stored result. Reusing a `RouterAction` throws `StateError`.
- **`UntilFn` stops when it returns `true`**, matching `Navigator.popUntil`;
  the matching route is kept. `entry` is `null` for non-queue routes such as
  framework dialogs.
- **`popUntilWithResult` delivers the result to the last popped route**;
  `pop` and `maybePop` forward their optional result to the popped route.
- **`updateLocation` is web-only.** `routeInformationParser` and
  `routeInformationProvider` are `null` by design; the router reports and
  reads browser history itself. On other platforms `updateLocation` is
  ignored.
- **The router handles route information through `history.state`.** Error
  entries and entries excluded from `toPrimitives` are not persisted, so a
  reload after landing on an error page restores the previous valid entry (or
  the URL path if there is no previous entry).
- **Query values have two trade modes.** `go('/a?x=1')` yields string values
  (`{'x': '1'}`), `go('/a', extra: {'x': 1})` keeps the Dart type. Generated
  page builders decode string values back to their parameter types.
- **`NRouter` construction requires a Flutter binding.** It calls
  `WidgetsFlutterBinding.ensureInitialized()`. In widget tests create a fresh
  `NRouter` (or `Routes.init(newInstance: true)`) per test.
- **Custom page builders must keep `entry.pageKey`.** Without a stable page
  key (or the `RouteQueueEntryPage` mixin) the `Navigator` treats refreshed
  pages as new routes and pop syncing breaks.
- **`RouteQueueEntry.of(context)` uses the inherited scope** installed by
  `NRouterPage.wrap`; outside a router page it returns `null`. Call it
  from `didChangeDependencies` or `build`, not before the widget is mounted.