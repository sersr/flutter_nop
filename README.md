# flutter_nop

Reactive state, scoped providers and a page-queue router for Flutter.

- **Nodes** hold state and notify the owners that read them.
- **`watch`** connects a reader (a widget element, a ref, a provider) to a node or provider explicitly.
- **Providers** are objects created lazily, rebuilt from their declared dependencies and disposed when the last owner leaves.
- **Router** keeps the page stack in a queue and renders it through `MaterialApp.router`.

Full guides:

- [doc/change_notifier.md](./doc/change_notifier.md) — state, providers, `watch`, lifecycle
- [doc/router.md](./doc/router.md) — routes, navigation, restoration, web history
- [example](./example/README.md) — runnable NRouter + change_notifier demo

## Install

```yaml
dependencies:
  flutter_nop: ^4.0.0
```

```dart
import 'package:flutter_nop/flutter_nop.dart'; // state + providers
import 'package:flutter_nop/router.dart';      // router
```

## Get Started

### 1. A counter with a node and `.ns`

```dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nop/flutter_nop.dart';

final count = 0.val; // AV<int> (ValueNotifierRef<int>)

void main() => runApp(const MaterialApp(home: CounterPage()));

class CounterPage extends StatelessWidget {
  const CounterPage({super.key});

  @override
  Widget build(BuildContext context) {
    // `.ns` makes this an element that owns a Ref. While the builder runs, a
    // plain `.value` read subscribes that element, so `count.value++` rebuilds it.
    return (() => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => count.value++,
              child: Text('count: ${count.value}'),
            ),
          ),
        )).ns;
  }
}
```

A node is created from any value:

```dart
final name = 'Ada'.val;                 // AV<String>
final optional = 'x'.valN;              // AV<String?>
final loading = false.val;              // AV<bool>
final items = <String>[].val.aList;     // AList<String>
final scores = <String, int>{}.val.aMap; // AMap<String, int>
final tags = <String>{}.val.aSet;        // ASet<String>
```

`AList` / `AMap` / `ASet` are extension types over a `ValueNotifierRef`:
mutating them (`items.add(...)`, `scores['a'] = 1`, `tags.add('x')`) publishes
once.

### 2. Derived state

A `NotifierRef` recomputes when the nodes it reads change. Give it a builder
that receives its own `Ref`; `.value` inside the builder is already scoped to
this node, and `watchRef(ref)` spells the edge out:

```dart
final first = 'Ada'.val;
final last = 'Lovelace'.val;

late final fullName = ((Ref ref) {
  return '${first.watchRef(ref)} ${last.watchRef(ref)}';
}).val; // NotifierRef<String>
```

Read it in a widget with `fullName.watch(context)` or `.value` inside `.ns`.
A derived node recomputes once per microtask when several sources change.
Async builders use `.val` on `Future<T> Function(Ref)` and expose
`valueAsync`.

### 3. A provider

A provider is a lazily created object cached by a `PageInstanceCreator` inside
a `PageScope`. The scope owns the instance, calls `ProviderBase` hooks, and
disposes it when the page scope is disposed:

```dart
final items = <String>[].val.aList;

final class CartSummary extends ProviderBase {
  CartSummary(this.count);

  final int count;

  static final provider = PageInstanceCreator<CartSummary>(
    () => CartSummary(items.value.length),
  );

  @override
  void onInit() => debugPrint('summary created');
  @override
  void onDispose() => debugPrint('summary disposed');
}

Widget cartSummary(BuildContext context) {
  final summary = CartSummary.provider.watch(context);
  return Text('${summary.count} items');
}
```

`ProviderContainer` (or a router page, which wraps its route in one) provides
the nearest `PageScope`. Use `PageInstanceCreator.shared(...)` when one instance
must be shared across pages: each reading page scope holds a lease and the
instance is disposed when the last one exits. `ProviderBase` methods can read a
dependency in the same scope with `Other.provider.watchProvider(this)`.

### 4. Router

`NRouter` implements `RouterConfig<RouteQueue>`, so it plugs into
`MaterialApp.router` directly:

```dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nop/router.dart';

final router = NRouter(rootPage: appRoutes); // appRoutes: NPageMain

void main() {
  runApp(MaterialApp.router(
    restorationScopeId: 'root',
    routerConfig: router,
  ));
}

// push / await the page result
final entry = router.go('/detail/42', extra: {'tab': 'info'});
final result = await entry.popped;
```

Routes are declared as an `NPageMain` / `NPage` tree, either by hand or
generated from `@RouterMain` / `@RouterPage` with `nop_gen`. See
[doc/router.md](./doc/router.md) for the route tree, navigation, redirects,
errors, restoration, web history and custom pages.

## `watch`: the whole rule

Reading state has two forms:

- **`value` on a node** subscribes only inside a read scope. The only scope is
  an element build pushed by `.ns` (or a derived node builder). Anywhere else —
  a plain `State.build`, an event handler, a test — `.value` is just a read and
  subscribes nothing.
- **`watch`** is the explicit form everywhere. `watch` returns the **value** (for
  a node) or the **instance** (for a provider), not a handle. The reader is
  named by the method:
  - `node.watch(context)` mounts that element,
  - `node.watchRef(ref)` mounts the ref itself,
  - `Other.provider.watchProvider(this)` reads in the current provider's page
    scope,
  - `creator.watch(context)` / `creator.read(scope)` reads a provider from a
    page scope.

| Where the read happens | Write this | What changes |
| --- | --- | --- |
| inside `.ns` builder | `node.value`, `node.watch(context)` | the `.ns` element rebuilds |
| plain `StatelessWidget` / `State.build` | `node.watch(context)` | that element rebuilds |
| `.ns` builder that also needs a `Ref` | `node.watchRef(ref)` | the `.ns` element rebuilds |
| derived node builder (`NotifierRef` / `NotifierRefAsync`) | `node.watchRef(ref)` | the derived node recomputes |
| inside a `ProviderBase` method | `Other.provider.watchProvider(this)` | reads/creates in the owner's `PageScope` |
| event handler / one-shot read | `creator.read(scope)` | builds on demand, no subscription |
| peek an already built provider | `creator.value(scope)` | `null` if not built; never builds |

Key consequences:

- `creator.watch(context)` returns the provider instance, not a `Ref`.
- A `Ref` is an owner with identity: reading the same node twice through one ref
  is **one** edge. Disposing the ref drops all of its edges, and a disposed ref
  cannot be reused.
- Owners are held weakly for notification; provider lifetime is owned by the
  enclosing `PageScope`, not by the watch edge.
- `.ns` scopes only its builder body. A `.value` read in the outer `build`
  before the builder runs is a plain read.

## Wrong vs. right

### 1. `.value` in a plain `build` does not subscribe

```dart
// WRONG: build is not a read scope; count changes never rebuild this widget.
class CounterText extends StatelessWidget {
  const CounterText({super.key});

  @override
  Widget build(BuildContext context) {
    return Text('${count.value}');
  }
}
```

```dart
// RIGHT (a): wrap the builder so `.value` subscribes the element.
class CounterText extends StatelessWidget {
  const CounterText({super.key});

  @override
  Widget build(BuildContext context) {
    return (() => Text('${count.value}')).ns;
  }
}
```

```dart
// RIGHT (b): name the element explicitly with watch(context).
class CounterText extends StatelessWidget {
  const CounterText({super.key});

  @override
  Widget build(BuildContext context) {
    return Text('${count.watch(context)}');
  }
}
```

### 2. Reading in the outer `build` is outside `.ns`

```dart
// WRONG: the string is evaluated before .ns pushes its ref, so nothing subscribes.
Widget build(BuildContext context) {
  final label = '${count.value}';
  return (() => Text(label)).ns;
}
```

```dart
// RIGHT: read inside the builder, or use watch(context) outside it.
Widget build(BuildContext context) {
  return (() => Text('${count.value}')).ns;
}

Widget build2(BuildContext context) {
  final label = '${count.watch(context)}';
  return Text(label);
}
```

### 3. Providers belong to a `PageScope`

```dart
// WRONG: watch(context) has no PageScope above it.
Widget build(BuildContext context) {
  final summary = CartSummary.provider.watch(context);
  return Text('${summary.count}');
}
```

```dart
// RIGHT: wrap the page/subtree in a ProviderContainer, or use
// a router page (routes are wrapped automatically).
ProviderContainer(
  child: Builder(
    builder: (context) {
      final summary = CartSummary.provider.watch(context);
      return Text('${summary.count}');
    },
  ),
)
```

### 4. Inside a `ProviderBase`, use `watchProvider(this)`

```dart
final class SyncService extends ProviderBase {
  SyncService() {
    _changes = Ref(onChanged: _onTokenChanged);
  }

  late final Ref _changes;

  void start() {
    // Read another provider in this owner's PageScope.
    final auth = AuthService.provider.watchProvider(this);
    auth.token.watch(_changes);
  }

  void _onTokenChanged() => debugPrint('token changed');

  @override
  void onDispose() => _changes.dispose();
}
```

### 5. `read()` and `value()` do not subscribe

```dart
// WRONG: read() builds the provider once but records no edge, so the widget
// never rebuilds when the summary changes.
Widget build(BuildContext context) {
  final summary = CartSummary.provider.read();
  return Text('${summary.count}');
}
```

```dart
// WRONG: value() is a peek; it returns null until something has built it.
Widget build(BuildContext context) {
  final summary = CartSummary.provider.value();
  return Text('${summary?.count}');
}
```

```dart
// RIGHT: watch(context) builds on first use and subscribes this element.
Widget build(BuildContext context) {
  final summary = CartSummary.provider.watch(context);
  return Text('${summary.count}');
}
```

Use `read()` in event handlers or one-shot logic where no rebuild is wanted;
use `value()` only to inspect an instance that may already exist.

### 6. Do not create `Ref()` in `build` or forget to dispose a long-lived one

```dart
// WRONG: a new Ref every build; old refs keep their edges and are never disposed.
Widget build(BuildContext context) {
  final ref = Ref();
  return Text('${count.watchRef(ref)}');
}
```

```dart
// RIGHT: use watch(context), or let `.ns` own the ref.
Widget build(BuildContext context) {
  return ((context, ref) => Text('${count.watchRef(ref)}')).ns;
}
```

```dart
// WRONG: a ref kept in State holds the provider edge after the State is gone.
class PageState extends State<Page> {
  final ref = Ref();

  @override
  void initState() {
    super.initState();
    count.watchRef(ref);
  }
}
```

```dart
// RIGHT: dispose a Ref you created yourself.
class PageState extends State<Page> {
  final ref = Ref();

  @override
  void initState() {
    super.initState();
    count.watchRef(ref);
  }

  @override
  void dispose() {
    ref.dispose();
    super.dispose();
  }
}
```

A ref owned by `.ns` is created and disposed by that element — do not dispose
it yourself.

### 7. Keep a watched node alive outside `build`

```dart
// WRONG: the watched node itself is created inline and kept nowhere. Every
// build makes a fresh node with fresh state; changes to it reach nobody.
Widget build(BuildContext context) => Text('${(0.val).watch(context)}');
```

```dart
// RIGHT: keep the node alive outside build, and watch it with a context or ref.
final count = 0.val;

void initState() {
  super.initState();
  count.watch(context); // or keep a Ref / ChangeNotifier and call watchRef/watchNotifier
}
```

```dart
// RIGHT: an element (context), Ref, mounted node, or ChangeNotifier can be a
// reader, and must stay alive for as long as the edge is needed.
final ref = Ref(onChanged: () => debugPrint('changed'));
count.watchRef(ref);
// ...
ref.dispose();
```

### 8. Do not create derived nodes inside `build`

```dart
// WRONG: a new NotifierRef on every build — it never gets disposed and its
// edges are rebuilt over and over.
Widget build(BuildContext context) {
  final total = ((Ref ref) => price.watchRef(ref) * qty.watchRef(ref)).val;
  return Text('${total.watch(context)}');
}
```

```dart
// RIGHT: declare the derived node once; dispose it only if it is owned by
// something whose lifetime ends.
late final total = ((Ref ref) => price.watchRef(ref) * qty.watchRef(ref)).val;

Widget build(BuildContext context) {
  return Text('${total.watch(context)}');
}
```

### 9. PageScope owns provider lifetime

```dart
// WRONG: no subscription at all when the widget needs updates.
final summary = CartSummary.provider.read(scope);
```

```dart
// RIGHT: a widget below a page scope watches it.
final summary = CartSummary.provider.watch(context);
```

Page-scoped instances live until their `PageScope` is disposed. Use
`PageInstanceCreator.shared(...)` when an instance must be shared across pages;
each reading page scope holds a lease and the last release calls `onDispose()`.

### 10. Ref ownership

A `Ref` you construct is yours to `dispose()`; refs created by `.ns` are disposed
by the element. Disposing a ref drops its edges. Keep long-lived refs owned by an
external object and dispose them when that object goes away.

## Providers in more detail

```dart
final user = PageInstanceCreatorParams<UserController, String>(
  (params) => UserController(params),
);

user.watch(context, '42');                      // (route group, '42') in this scope
user.watch(context, '42', group: 'editor');    // (editor, '42')
user.watch(context, '42', autoGroup: false);    // (null, '42')
user.read(scope, '42');                         // one-shot read, no edge
user.value(scope, '42');                        // peek, null before built
```

- `PageInstanceCreator` factories take no `Ref`; `PageInstanceCreatorParams`
  factories receive `params`.
- `PageInstanceCreator.shared` / `PageInstanceCreatorParams.shared` share one
  instance across page scopes with lease counting.
- `ProviderBase` hooks: `onInit`, `onDispose`, `mounted`, `isClosed`.
  `mounted` is true while the owning scope is alive.
- Context reads (`watch`, `readPage`) resolve `group` from
  `RouteQueueEntry.getGroup(context)` by default (`autoGroup: true`); an explicit
  `group` takes precedence, and `autoGroup: false` keeps it `null`.
- `watchProvider` follows the same `autoGroup` rules, resolving from the
  owner's `PageScope.groupId`.
- Read `creator.value(scope, ...)` / `creator.read(scope, ...)` with the same
  `group` / `params` you watched with.
- A failed factory is not cached; the next read retries.
- `MultiNotifierRef` creates keyed `NotifierRef` instances.

## Router in more detail

Hand-written page tree:

```dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nop/router.dart';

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
  ],
);

final router = NRouter(rootPage: appRoutes, restorationId: 'app');
```

Navigation:

```dart
final entry = router.go('/detail/42');           // push by location
final entry2 = router.goPage(detailPage, params: {'id': '42'});
final result = await entry.popped;               // result from pop()

router.goReplacement('/settings', result: 'replaced'); // replace top entry
router.pop('done');                              // complete top entry's popped
router.maybePop();
router.popUntil((entry, route) => entry?.path == '/home');
```

Generated routes with `nop_gen`:

```yaml
dependencies:
  nop: any
dev_dependencies:
  nop_gen: any
  build_runner: any
```

```dart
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
```

```bash
dart run build_runner build --delete-conflicting-outputs
```

```dart
Routes.init();
final router = Routes.router;

MaterialApp.router(
  restorationScopeId: 'root',
  routerConfig: router,
);

// every call returns a single-use RouterAction
final entry = NavRoutes.detail(id: '42', groupId: NPage.newGroupKey).go();
// remove entries until (entry) => true, then push
NavRoutes.homePage().pushAndRemoveUntil((entry) => entry.nPage.fullPath == '/');
// remove every entry, making home the root page
NavRoutes.homePage().goRemoveAll();
```

See [doc/router.md](./doc/router.md) for the full API, results, redirects,
error pages, restoration, web `updateLocation`, custom pages and caveats.

## Tests and example

- [doc/change_notifier.md](./doc/change_notifier.md) — complete state/provider guide
- [doc/router.md](./doc/router.md) — complete router guide
- [example](./example/README.md) — runnable NRouter + change_notifier demo