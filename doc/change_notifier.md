# change_notifier

A small reactive layer on top of `ValueNotifier`: **nodes** that hold a value and
the readers watching it, **scopes** that rebuild an element when a node changes,
and **page-scoped providers** that create an object, run its lifecycle, and
dispose it with the page.

Everything described here lives in `lib/src/change_notifier/`.

| Piece | File | Responsibility |
| --- | --- | --- |
| `ValueNotifierRef` / `ValueListenableRef` / `AList` / `AMap` / `ASet` | `value_notifier.dart`, `notifier_list.dart`, `notifier_map.dart`, `notifier_set.dart` | observable state |
| `NotifierRef` / `NotifierRefAsync` / `MultiNotifierRef` | `notifier.dart`, `multi_notifier_ref.dart` | derived (computed) state and keyed multi-instance nodes |
| `NotifyScope` (`.ns`) | `notify_scope.dart` | the element that owns a `Ref` and rebuilds |
| `RefListenableMixin` / `RefNodeMixin` | `ref.dart`, `ref_node.dart` | dependents, cascade, the node's own `childRef` |
| `PageScope` / `PageScopeProvider` / `PageInstanceCreator` | `page_scope.dart` | deterministic page lifetime, object cache, shared leases |
| `ProviderContainer` | `provider_container.dart` | widget that owns a `PageScope` for its subtree |
| `ProviderBase` / `ProviderParamsBase` | `provider_base.dart` | lifecycle hooks for cached objects |
| `Ref` / `RefParams` | `ref.dart` | the reader handle |

Contents: [1 reading](#1-reading) · [2 notifiers](#2-notifiers) ·
[3 derived](#3-derived-state) · [4 providers](#4-providers) ·
[5 lifecycle](#5-lifecycle) · [6 refresh and invalidate](#6-refresh-and-invalidate) ·
[7 routes](#7-routes) · [8 gotchas](#8-gotchas)

## 1. Reading

A read subscribes only inside an **element build** (`.ns`) where a synchronous
read scope is pushed. Everywhere else `.value` is a plain read. The explicit
forms name the reader directly:

| how | returns | registers |
| --- | --- | --- |
| `node.value` | the value | yes — inside an element build only |
| `node.watch(context)` | the value | yes — the element is the reader |
| `node.watchRef(ref)` | the value | yes — the ref is the reader |
| `watchNotifier(notifier)` | the value / the instance | yes — the notifier is the reader |
| `creator.watch(context)` / `creator.watchProvider(owner)` | the provider instance | yes — reads from the page scope |

`watch` entry points are typed by owner, and each method records exactly that
owner rather than whatever scope happens to be reading. A bare `Object` is not
used as an edge owner.

```dart
final count = 0.val;                       // ValueNotifierRef<int>

count.value;                               // read + edge to the current scope
count.watchRef(ref);                       // read + edge to whoever owns ref
Text('${count.watch(context)}');           // read + this element rebuilds
```

`.ns` takes three builder shapes:

| builder | extension | result |
| --- | --- | --- |
| `Widget Function()` | `NsPlainExt` | `Ns.plain` |
| `WidgetBuilder` | `NsContextExt` | `Ns.context` |
| `ProviderCallback` | `NsBuilderExt` | `Ns` |

All three push the element's own `Ref` for the duration of the builder, so a
bare `.value` inside subscribes that element. The `ProviderCallback` shape also
receives the ref explicitly.

```dart
Widget buildCounter() {
  return (context, ref) {
    final value = count.watchRef(ref);
    return Text('$value');
  }.ns;
}
```

## 2. Notifiers

```dart
final count = 0.val;            // ValueNotifierRef<int>, initial value 0
final maybe = 'x'.valN;         // ValueNotifierRef<String?>
final empty = 'x'.valInitNull;  // ValueNotifierRef<String?> starting at null
final items = <String>[].val.aList;    // AList<String>
final index = <String, int>{}.val.aMap; // AMap<String, int>
final tags = <String>{}.val.aSet;       // ASet<String>
```

`ValueNotifierRef` is a node with its own value: `value = v` publishes (watched
elements first, then dependents). `AList` / `AMap` / `ASet` are extension types
over it and notify after a mutation — most mutators publish unconditionally, so
`addAll([])` still notifies; comparing mutators (`clear()` on an empty list,
`remove()` of a missing element, `AMap[]=` with an identical value, and
no-op set mutations such as adding an existing element) stay silent.

Mutators publish as part of the mutation, not before it, so a listener always
sees the new value.

### value and its scope

`value` subscribes whatever is reading right now:

```dart
Widget build() => (context) {
  final a = count.value;   // subscribes this element: a change rebuilds it
  return Text('$a');
}.ns;
```

"Whatever is reading right now" is a **stack of element contexts**, pushed for
one synchronous call and popped when it returns — no zone, so an exception or an
early `return` cannot leave a reader behind. Only `.ns` element builds push a
scope. A plain `State.build`, event handler, factory, or test body reads
without subscribing.

The refs are the same ones `watchRef(ref)` and `watch(context)` use, so styles
mix: `.value` for a scoped read, `watch(context)` / `watchRef(ref)` to be
explicit. `autoHoldEnabledGlobal` and `RefListenableMixin.autoHoldEnabled` can
turn automatic subscription off.

An existing notifier is wrapped, not copied:

```dart
final wrapped = notifier.al;        // same node for the same notifier
```

## 3. Derived state

`NotifierRef` / `NotifierRefAsync` compute a value from nodes read through their
own `childRef`:

```dart
late final hint = ((Ref ref) {
  if (valid.value == 0) return '';   // outside .ns: plain read
  return text.watchRef(ref);          // explicit edge
}).val;                              // NotifierRef<String>

late final ipInfo = ((Ref ref) async {
  return IpAddr.getIpInfo();
}).val;                              // NotifierRefAsync<IpInfo>
```

`NotifierRefAsync` keeps the last good value in `value`, exposes a `Future` in
`valueAsync`, and retries a failed computation after `retryDuration`.

A recompute is scheduled in a microtask, so several source changes in one frame
recompute once; reading `value` on a synchronous node while stale computes right
away instead of waiting for that microtask. `NotifierRefAsync.value` only returns
the cached value, so use `valueAsync` when the fresh one is needed now.

Derived nodes notify their readers only when the computed value changes (`!=`).
The first value and a recovery after an error always publish. `refresh()` forces
a recompute and republishes even when the recomputed value is equal.

An owner must call `dispose()` on a standalone derived node: it holds edges on
everything it read and, for the async one, up to one timer.

`MultiNotifierRef<T, P>` is the keyed multi-instance form of `NotifierRef`, and
`MultiNotifierRefAsync<T, P>` is the async form of the same. Each
`(group, key ?? params)` gets its own node; when the last dependency leaves,
release is scheduled in a microtask so an element rebuild that is about to
re-attach does not lose the node. The async form's `watch` returns the cached
value and `valueAsync` returns the fresh future.

## 4. Providers

A provider is an object cached by a `PageInstanceCreator` or
`PageInstanceCreatorParams` inside a `PageScope`. Creation is deterministic:
the scope owns the instance and disposes it with the page.

```dart
final class SettingController extends ProviderBase {
  SettingController();
  static final provider = PageInstanceCreator<SettingController>(
    () => SettingController(),
  );

  @override
  void onInit() {}
  @override
  void onDispose() {}
}

// inside a widget below a PageScopeProvider / ProviderContainer
final controller = SettingController.provider.watch(context);
```

`PageInstanceCreator` takes a zero-argument factory and keys the cache by
`group`; `PageInstanceCreatorParams` takes a `T Function(P params)` factory and
keys the cache by `(group, params)`.

### Normal and shared creators

- `PageInstanceCreator(...)` keeps its cache in the reading `PageScope`. Each
  page that wraps its subtree in a `ProviderContainer` gets its own instance,
  disposed when that scope is disposed.
- `PageInstanceCreator.shared(...)` shares one instance across every
  `PageScope` that reads it. Each reading scope holds a lease; the last release
  disposes the shared host scope and removes the cache entry. The same rules
  apply to `PageInstanceCreatorParams.shared`.

```dart
final class ClientManager extends ProviderBase {
  ClientManager();
  static final provider =
      PageInstanceCreator<ClientManager>.shared(ClientManager.new);
}
```

### Reading a provider

| where | call | returns |
| --- | --- | --- |
| a widget below a page scope | `SettingController.provider.watch(context)` | the instance |
| inside a `ProviderBase` method | `Other.provider.watchProvider(this)` | the instance in this owner's scope |
| one-shot read with a known scope | `creator.read(scope)` | the instance, cached in that scope |
| peek without creating | `creator.value(scope)` | the instance or `null` |

`watchProvider(this)` finds the owner's `_pageScope`; the owner must have been
created by a `PageScope`. A `ProviderBase` created by the scope has `_pageScope`
set before `onInit()` runs and cleared before `onDispose()` runs. `mounted` is
true while that scope is alive.

### Cache keys

Every read accepts an optional `group`; with parameters, `params` comes after
`group` in the cache key. Context reads (`watch`, `readPage`, `readPageParams`)
and `watchProvider` default `autoGroup` to `true`: context reads resolve `group`
from `RouteQueueEntry.getGroup(context)`, while `watchProvider` resolves it from
the owner's `PageScope.groupId`:

```dart
final profileCreator =
    PageInstanceCreatorParams<ProfileController, String>(
  ProfileController.new,
);

profileCreator.watch(context, 'abc');                    // cache key: (entry group, 'abc')
profileCreator.read(scope, 'abc');                       // one-shot read
profileCreator.value(scope, 'abc');                      // peek, never builds
profileCreator.watch(context, 'abc', group: 'editor');    // (editor, 'abc')
profileCreator.watch(context, 'abc', autoGroup: false);  // (null, 'abc')
```

A `PageInstanceCreator` factory takes no `Ref` and has no `withoutRef` variant
or cycle-detection error. A factory constructs the object; dependencies that
need lifecycle-scoped access use `other.provider.watchProvider(this)` inside the
instance or an explicit `Ref`.

## 5. Lifecycle

A provider instance is created on first read and lives in its `PageScope`.

- `PageScope.read` stores the object, sets `_pageScope` for a `ProviderBase`,
  then calls `onInit()`. If `onInit()` throws, the entry is removed and the
  scope field is cleared.
- The disposer is registered after `onInit()`, so nested dependencies acquired
  during `onInit()` are disposed first when the scope unwinds.
- `PageScope.dispose()` runs disposers in reverse creation order:
  `ProviderBase` clears `_pageScope` and calls `onDispose()`, `ChangeNotifier`
  is disposed (including `NotifierRef`), nested `PageScope`s are disposed, and
  `addCleanup` callbacks run. Disposal is idempotent.
- Shared creators keep an independent host `PageScope`; each reading scope
  retains a lease. When the last lease is released, the host scope is disposed
  and its cache entry removed. An object watched through
  `watchProvider(this)` from a shared controller is owned by that controller's
  host scope, not by the widget page.
- `ProviderBase` hooks: `onInit`, `onDispose`; `mounted` / `isClosed` report
  whether the owning scope is still alive.
- `WeakReference` edges on nodes are still used for change notification
  (`RefListenableMixin._weakRefs`); object lifetime is no longer driven by
  those edges. GC only removes dead notification edges.

### Page scope and widgets

`ProviderContainer` creates a `PageScope` and exposes it through
`PageScopeProvider`:

```dart
ProviderContainer(
  child: Builder(
    builder: (context) {
      final summary = CartSummary.provider.watch(context);
      return Text('${summary.total}');
    },
  ),
)
```

`context.pageScope` returns the nearest scope, and
`context.readPage(creator)` / `context.readPageParams(creator, params)` read
from it without subscribing.

Scopes are also weakly registered on their nearest ancestor `NavigatorState`
and disposed with their host widget. When a context has no `PageScopeProvider`
above it, such as an overlay dialog route pushed on a nested navigator,
`pageScope` falls back to the nearest live registered scope on that navigator
or its root navigator.

The router wraps every route entry in a `ProviderContainer`, so pages have a
route-level `PageScope` by default. An app root may add another
`ProviderContainer` for a longer-lived scope.

### Internal reads

Inside a `ProviderBase` method, `other.provider.watchProvider(this)` reads or
creates the dependency in the same `PageScope` as the owner. Internal
dependencies are not reference-counted separately: they are disposed when the
owner's scope unwinds. `read()` is not a cross-page global; pass an explicit
`PageScope` or use `watchProvider(this)` from a live owner.

## 6. Refresh and invalidate

```dart
node.refresh();       // publish a node again (computed nodes recompute first)
ref.invalidate();     // notify the ref's own listeners and onChanged
```

`ref.invalidate()` notifies the ref's own listeners and calls its optional
`onChanged`; it never reaches providers this ref read — a read is only an edge
the provider uses to push changes back.

A node calls `invalidateDependents()` to tell its owners; the dispatch by type
happens in `RefListenableMixin._invalidate`:

| owner | what happens |
| --- | --- |
| `Element` / `State` (mounted) | `markNeedsBuild()` |
| `Rebuildable` (mounted) | `markNeedsBuild()` |
| `Ref` | `invalidate()` → listeners + `onChanged` |
| `ChangeNotifier` with listeners | `notifyListeners()` |
| anything else | ignored |

The dispatch never throws: an exception is logged, so one broken owner cannot
stop the rest of the loop.

Providers are not rebuilt by an upstream node change: they live until their
`PageScope` disposes them. Call a method on the provider to refresh its own
state, or read a fresh scope when a new lifetime is intended. There is no
`InstanceManager.refresh` or creator-level rebuild hook.

## 7. Routes

`ProviderContainer` is a widget-level lifetime scope, not a route manager: it
can wrap any subtree (a page body, a tab, an app-level shell). The flutter_nop
router wraps each route entry in a `ProviderContainer`, so a page's normal
`PageInstanceCreator` instances live exactly as long as that route's subtree.
`PageInstanceCreator.shared` instances stay alive while at least one reading
page scope holds a lease and dispose when the last one goes.

What is left of the route side is not about providers: `NRouterPage.wrap`
puts the route's child inside a `RouteQueueEntryScope`, so the subtree can find
the entry and its `ModalRoute` without walking up, and an optional restoration
scope carries the bucket down.

## 8. Gotchas

- **Reading `.value` subscribes only inside an element build.** A `.ns` builder
  pushes its ref for the duration of one synchronous call; anywhere else
  `.value` is a plain read. Use `watch(context)` / `watchRef(ref)` to spell an
  edge out, and `scope.read(creator)` or `creator.read(scope)` for no edge.
- `watch` returns the object or value itself, not a handle.
- `AList` / `AMap` mostly publish unconditionally, so mutators can be used to
  force a refresh from the outside. `ASet` only notifies when membership
  actually changes.
- A `Ref` you build yourself is yours to `dispose()`; refs created by `.ns` are
  disposed by the element.
- A derived `NotifierRef` has no owner: call `dispose()` when the object that
  declared it goes away, or its edges and retry timer outlive it.
- `provider.watch(context)` requires a `PageScope` above the context. Wrap the
  page in `ProviderContainer`; otherwise reading throws
  instead of silently creating an unmanaged provider.
- `PageInstanceCreator.shared` releases only when the last reading page scope
  is disposed. Do not read a shared creator with a long-lived root scope if the
  intent is to release it with a single page.
- Disposing a `PageScope` clears `ProviderBase.mounted` before `onDispose()`
  runs; do not read `mounted` to mean "still usable" inside `onDispose()`.