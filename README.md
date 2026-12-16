# flutter_nop

Reactive state, scoped providers and a page-queue router for Flutter.

- **Nodes** hold state and notify the owners that read them.
- **`watch`** connects a reader (a widget element, a ref, a provider) to a node or provider explicitly.
- **Providers** are objects created lazily, rebuilt from their declared dependencies and disposed when the last owner leaves.
- **Router** keeps the page stack in a queue and renders it through `MaterialApp.router`.

Full guides:

- [doc/change_notifier.md](./doc/change_notifier.md) — state, providers, `watch`, lifecycle
- [doc/router.md](./doc/router.md) — routes, navigation, restoration, web history
- [router_demo](https://github.com/sersr/router_demo) — example app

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
```

`AList` / `AMap` are extension types over a `ValueNotifierRef`: mutating them
(`items.add(...)`, `scores['a'] = 1`) publishes once.

### 2. Derived state

A `NotifierRef` recomputes when the nodes it reads change. Give it a builder
that receives its own `Ref`; `.value` inside the builder is already scoped to
this node, and `watch(ref)` spells the edge out:

```dart
final first = 'Ada'.val;
final last = 'Lovelace'.val;

late final fullName = ((Ref ref) {
  return '${first.watch(ref)} ${last.watch(ref)}';
}).val; // NotifierRef<String>
```

Read it in a widget with `fullName.watch(context)` or `.value` inside `.ns`.
A derived node recomputes once per microtask when several sources change.
Async builders use `.val` on `Future<T> Function(Ref)` and expose
`valueAsync`.

### 3. A provider

A provider is a lazily created object cached by an `InstanceCreator`. Its
factory receives the provider's own `Ref`; dependencies that should **rebuild
the provider** are declared there with `watch(ref)`:

```dart
final items = <String>[].val.aList;
final discount = false.val;

final class CartSummary extends ProviderBase {
  CartSummary(this.count, this.discount);

  final int count;
  final bool discount;

  static final provider = InstanceCreator(
    (ref) => CartSummary(
      items.watch(ref).length, // recreate edge: items -> CartSummary
      discount.watch(ref),     // recreate edge: discount -> CartSummary
    ),
  );

  @override
  void onInit() => debugPrint('summary created');
  @override
  void onDispose() => debugPrint('summary disposed');
}

Widget cartSummary() {
  return (context, ref) {
    final summary = CartSummary.provider.watch(ref);
    return Text('${summary.count} items${summary.discount ? ' · sale' : ''}');
  }.ns;
}
```

`CartSummary.provider.watch(context)` is the shorter form when the widget has
no ref of its own — it mounts the element itself and rebuilds it when the
provider changes:

```dart
Widget cartSummary(BuildContext context) {
  final summary = CartSummary.provider.watch(context);
  return Text('${summary.count} items');
}
```

The provider is built on first `watch` and lives while at least one owner
watches it; after the last owner leaves it is disposed at the end of the turn
(`onDispose`). There is no container and no `dispose()` call to remember.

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
  an element build pushed by `.ns` (or a derived/provider builder). Anywhere
  else — a plain `State.build`, an event handler, a test — `.value` is just a
  read and subscribes nothing.
- **`watch(owner)`** is the explicit form everywhere. `watch` returns the
  **value** (for a node) or the **instance** (for a provider), not a handle.
  `owner` names the reader:
  - a `BuildContext` mounts that element (`watch(context)`),
  - a `Ref` mounts the ref itself (`watch(ref)`),
  - inside a `ProviderBase`, `this` is the owner: `watch(this)` holds what the
    method reads for the instance's lifetime.

| Where the read happens | Write this | What changes |
| --- | --- | --- |
| inside `.ns` builder (`() => ... .ns`, `(context) => ... .ns`, `(context, ref) => ... .ns`) | `node.value`, `provider.watch(context)` | the `.ns` element rebuilds |
| plain `StatelessWidget` / `State.build` | `node.watch(context)`, `provider.watch(context)` | that element rebuilds (works with or without `.ns`) |
| `.ns` builder that also needs a `Ref` for providers | `(context, ref) => ... provider.watch(ref)` | the `.ns` element rebuilds |
| provider factory (`InstanceCreator` / `InstanceCreatorParams`) | `other.watch(ref)`, `node.watch(ref)` | the provider is rebuilt when the source changes |
| derived node builder (`NotifierRef` / `NotifierRefAsync`) | `node.value` or `node.watch(ref)` | the derived node recomputes |
| `ProviderBase` method that needs to **hold** a provider | `other.watch(this)` | the edge lives as long as the instance; the instance is **not** rebuilt |
| `ProviderBase` method that needs to **react** | own `Ref(onChanged: ...)`, dispose in `onDispose()` | callback on change; not a rebuild |
| event handler / one-shot read, no edge | `creator.read()` | builds on demand, no subscription |
| peek an already built provider | `creator.value()` | `null` if not built; never builds |

Key consequences:

- `creator.watch(context)` returns the provider instance, e.g.
  `CartSummary`, not a `Ref`. Read its fields/methods from it.
- A `Ref` is an owner with identity: reading the same provider twice through
  one ref is **one** edge. Disposing the ref drops all of its edges, and a
  disposed ref cannot be reused.
- Owners are held weakly; a provider never pins a reader. A mounted element
  or kept ref is what keeps a provider alive.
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

### 3. A provider factory must declare `watch(ref)`, `.value` records no edge

```dart
// WRONG: `.value` is a plain read in the factory; CartSummary is never
// rebuilt when items changes.
final summary = InstanceCreator(
  (ref) => CartSummary(items.value.length),
);
```

```dart
// RIGHT: watch(ref) records the recreate edge for this provider.
final summary = InstanceCreator(
  (ref) => CartSummary(items.watch(ref).length),
);
```

### 4. Dependencies belong in the factory, not in a `ProviderBase` constructor

```dart
// WRONG: the constructor body is not where provider edges come from; the
// instance keeps the first value forever.
final class CartSummary extends ProviderBase {
  CartSummary() {
    count = items.value.length;
  }
  late final int count;

  static final provider = InstanceCreator((ref) => CartSummary());
}
```

```dart
// RIGHT: take the computed dependency as a constructor argument from the factory.
final class CartSummary extends ProviderBase {
  CartSummary(this.count);
  final int count;

  static final provider = InstanceCreator(
    (ref) => CartSummary(items.watch(ref).length),
  );
}
```

Inside a `ProviderBase` method, `watch(this)` does not rebuild the
instance — it only **holds** what it reads for the lifetime of the instance:

```dart
final class SyncService extends ProviderBase {
  SyncService() {
    _changes = Ref(onChanged: _onTokenChanged);
  }

  late final Ref _changes;

  void start() {
    // Hold auth for as long as SyncService lives; SyncService itself is not rebuilt.
    auth.watch(this);
    // React to token changes without rebuilding SyncService.
    token.watch(_changes);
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
  return Text('${count.watch(ref)}');
}
```

```dart
// RIGHT: use watch(context), or let `.ns` own the ref.
Widget build(BuildContext context) {
  return ((context, ref) => Text('${count.watch(ref)}')).ns;
}
```

```dart
// WRONG: a ref kept in State holds the provider edge after the State is gone.
class PageState extends State<Page> {
  final ref = Ref();

  @override
  void initState() {
    super.initState();
    CartSummary.provider.watch(ref);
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
    CartSummary.provider.watch(ref);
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

### 7. Do not pass a throwaway owner or watch a throwaway node

```dart
// WRONG: `owner` in `count.watch(owner)` is the reader, not the watched value.
// A temporary Object has no external reference and no rebuild meaning: it is
// held weakly, notified nobody, and is collectable right away.
count.watch(Object());

// WRONG: the watched node itself is created inline and kept nowhere. Every
// build makes a fresh node with fresh state; changes to it reach nobody.
Widget build(BuildContext context) => Text('${(0.val).watch(context)}');
```

```dart
// RIGHT: keep the node alive outside build, and use an owner with meaning.
final count = 0.val;

void initState() {
  super.initState();
  count.watch(context); // or keep a Ref / ChangeNotifier and watch that
}
```

```dart
// RIGHT: use an element (context), a Ref, a mounted node, or a ChangeNotifier
// as owner, and keep that owner alive for as long as the edge is needed.
final ref = Ref(onChanged: () => debugPrint('changed'));
count.watch(ref);
// ...
ref.dispose();
```

### 8. Do not create derived nodes inside `build`

```dart
// WRONG: a new NotifierRef on every build — it never gets disposed and its
// edges are rebuilt over and over.
Widget build(BuildContext context) {
  final total = ((Ref ref) => price.watch(ref) * qty.watch(ref)).val;
  return Text('${total.watch(context)}');
}
```

```dart
// RIGHT: declare the derived node once; dispose it only if it is owned by
// something whose lifetime ends.
late final total = ((Ref ref) => price.watch(ref) * qty.watch(ref)).val;

Widget build(BuildContext context) {
  return Text('${total.watch(context)}');
}
```

### 9. Owner lifetime: `watch(context)` versus `read()`

```dart
// WRONG: the screen needs updates, but uses a one-shot read.
final summary = CartSummary.provider.read();
```

```dart
// RIGHT: a widget that shows changing data watches it.
final summary = CartSummary.provider.watch(context);
```

A provider is not a global singleton unless something keeps watching it. A
screen's provider lives as long as the elements watching it; if state has to
outlive the widget, keep it watched from a longer-lived owner (a node read by
multiple routes, or an app-level element).

## Providers in more detail

```dart
final user = InstanceCreatorParams<UserController, String>(
  (ref) => UserController(ref.params),
);

user.watch(context, '42');                    // rebuild on change, cache key ('42')
user.watch(ref, '42', group: 'editor');       // separate cache entry
user.watch(context, '42', key: 'shared');     // `key` overrides `params` in the key
user.read('42');                              // one-shot read, no edge
user.value('42');                             // peek, null before built
user.refresh('42');                           // rebuild the live instance once
InstanceManager.refresh();                    // rebuild every live instance
```

- `InstanceCreator.withoutRef(() => Obj())` (and the `Params` variant) is for
  factories that declare no dependencies.
- `ProviderBase` hooks: `onInit`, `onRefresh`, `onDispose`, `mounted`,
  `isClosed`; pass `this` to `watch` for an edge that lives as long as the
  instance.
- Read `creator.value()`/`creator.read()` with the same `group`/`key`/`params`
  you watched with.
- A failed factory is not cached; the next read retries.
- `creator.refresh()` runs the factory again and notifies watchers when the
  result changed. A creator whose product is a live node is never rebuilt;
  refresh the node itself.

## Router in more detail

Hand-written page tree:

```dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nop/router.dart';

final appRoutes = NPageMain(
  path: '/',
  pageBuilder: (entry) => MaterialIgnorePage(
    key: entry.pageKey,
    entry: entry,
    child: const HomePage(),
  ),
  pages: [
    NPage(
      path: 'detail/:id',
      pageBuilder: (entry) => MaterialIgnorePage(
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
import 'package:nop/nop.dart';

part 'routes.g.dart';

@RouterMain(
  page: HomePage,
  pages: [RouterPage(page: DetailPage)],
)
abstract class _Routes {}
```

```bash
dart run build_runner build --delete-conflicting-outputs
```

```dart
Routes.init(restorationId: 'app');
final router = Routes.router;

MaterialApp.router(
  restorationScopeId: 'root',
  routerConfig: router,
);

// every call returns a single-use RouterAction
final entry = NavRoutes.detail(id: '42').go();
```

See [doc/router.md](./doc/router.md) for the full API, results, redirects,
error pages, restoration, web `updateLocation`, custom pages and caveats.

## Tests and example

- [doc/change_notifier.md](./doc/change_notifier.md) — complete state/provider guide
- [doc/router.md](./doc/router.md) — complete router guide
- [router_demo](https://github.com/sersr/router_demo) — runnable demo app