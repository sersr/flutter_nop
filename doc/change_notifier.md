# change_notifier

A small reactive layer on top of `ValueNotifier`: **nodes** that hold a value and
the readers watching it, **scopes** that rebuild an element when a node changes,
and **providers** that build a cached object lazily and dispose it once nothing
reads it.

A read subscribes only inside an **element build**, which is the one place a
read scope is pushed: the `.ns` element pushes its own ref for one synchronous
builder call, and `.value` inside that call records the edge. Everywhere else a
read is a plain read — a factory and a node builder create objects and run their
constructors, so the edges they want are written with `watchRef(ref)` / `watchProvider(this)`, and
`watch(context)` names the element explicitly.

Everything described here lives in `lib/src/change_notifier/`.

| Piece | File | Responsibility |
| --- | --- | --- |
| `ValueNotifierRef` / `ValueListenableRef` / `AList` / `AMap` | `value_notifier.dart`, `notifier_list.dart`, `notifier_map.dart` | observable state |
| `NotifierRef` / `NotifierRefAsync` | `notifier.dart` | derived (computed) state |
| `NotifyScope` (`.ns`) | `notify_scope.dart` | the element that owns a `Ref`, a `ContainerManager` and rebuilds |
| `RefListenableMixin` / `RefNodeMixin` | `ref.dart`, `ref_node.dart` | dependents, cascade, the node's own `childRef` |
| `ProviderMixin` + `_InstanceSlotMixin` + `_ProviderInstance` | `provider.dart` | instance lifetime on the provider side |
| `CreatorMixin` / `InstanceCreator` / `InstanceCreatorParams` | `provider_creator.dart` | cache + factory + read API + cycle detection |
| `InstanceManager` | `provider_creator.dart` | registry of live creators, global refresh |
| `ProviderMixin` / `ProviderBase` | `provider.dart`, `provider_base.dart` | read API of one instance, and the base class objects get |
| `CreationFrame` / `CircularDependencyError` / `ProviderNotReadyError` | `provider_error.dart` | creation cycle detection and errors |
| `Ref` / `RefParams` | `ref.dart` | the reader handle |

Contents: [1 reading](#1-reading) · [2 notifiers](#2-notifiers) ·
[3 derived](#3-derived-state) · [4 providers](#4-providers) ·
[5 lifecycle](#5-lifecycle) · [6 refresh and invalidate](#6-refresh-and-invalidate) ·
[7 routes](#7-routes) · [8 gotchas](#8-gotchas)

## 1. Reading

Inside an element build (see [§2](#value-and-its-scope)) `.value` already
subscribes. The explicit forms name the reader when you want to be sure, or when
the read happens outside a build:

| how | returns | registers |
| --- | --- | --- |
| `node.value` | the value | yes — inside an element build only |
| `node.watch(context)` / `provider.watch(context)` | the value / the instance | yes — the element is the reader |
| `node.watchRef(ref)` / `provider.watchRef(ref)` | the value / the instance | yes — the ref is the reader |
| `creator.watchProvider(owner)` | the instance | yes — the owner provider is the reader |
| `watchNotifier(notifier)` / `watchNode(node)` | the value / the instance | yes — the notifier or node is the reader |

The `watch` entry points are typed by owner: `watch(BuildContext)` mounts the
element, `watchRef(Ref)` mounts the ref, and only `CreatorMixin` exposes
`watchProvider(ProviderBase)` so a provider instance's dependency enters its
owner slot's `_owners`. A bare `Object` is not accepted, and an unsupported
owner fails at registration instead of being silently ignored. Each method
records exactly that owner, never the scope that happens to be reading.

```dart
final count = 0.val;                       // ValueNotifierRef<int>

count.value;                               // read + edge to the current scope
count.watchRef(ref);                      // read + edge to whoever owns ref
Text('${count.watch(context)}');           // read + this element rebuilds
```

`.ns` takes three builder shapes:

| builder | extension | result |
| --- | --- | --- |
| `Widget Function()` | `NsPlainExt` | `Ns.plain` |
| `WidgetBuilder` | `NsContextExt` | `Ns.context` |
| `ProviderCallback` | `NsBuilderExt` | `Ns` |

All three are the same read scope: the element pushes its own `Ref`
while the builder runs, so `.value` inside subscribes that element. Only the
signature differs — the `ProviderCallback` shape also receives the ref.

```dart
Widget buildCounter() {
  return (context, ref) {
    final controller = Counter.provider.watchRef(ref).value;
    return Text('${controller.count.watchRef(ref)}');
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
```

`ValueNotifierRef` is a node with its own value: `value = v` publishes (watched
elements first, then dependents). `AList` / `AMap` are extension types over it
and notify after a mutation — most mutators publish unconditionally, so
`addAll([])` still notifies; the ones that compare first (`clear()` on an empty
list, `remove()` of a missing element, `AMap[]=` with an identical value) stay
silent.

```dart
final items = <String>[].val.aList;
items.add('a');     // publishes
items[0] = 'b';     // publishes
items.notify();     // publish without a change, the owner's "force" switch
```

Mutators publish as part of the mutation, not before it, so a listener always
sees the new value. `addAll([])` and a no-op `sort()` still notify on purpose.

### value and its scope

`value` subscribes whatever is reading right now:

```dart
Widget build() => (context) {
  final a = count.value;   // subscribes this element: a change rebuilds it
  return Text('$a');
}.ns;
```

"Whatever is reading right now" is a **stack of refs**, pushed for one
synchronous call and popped when it returns — no zone, so an exception or an
early `return` cannot leave a reader behind:

| pushed by | covers |
| --- | --- |
| a `.ns` element | its `build` callback; both builder shapes |
| a `NotifierRef` / `NotifierRefAsync` recompute | the synchronous part of the builder |
| a provider factory | the synchronous part of the factory |

Outside all three (a plain `State.build`, an event handler, a test body) `value`
is just a read and subscribes nothing. The refs are the same ones `watchRef(ref)`
and `watch(context)` use, so the styles mix: `.value` for a scoped read,
`watch(context)` / `watchRef(ref)` to be explicit. There is no opt-out getter — to read without
subscribing, read outside the scope, or fetch the object once through
`provider.read()` on the provider side.

An existing notifier is wrapped, not copied:

```dart
final wrapped = notifier.al;        // same node for the same notifier
```

`ValueListenableRef(notifier)` keeps one node per source notifier (keyed weakly
by that notifier), so repeated `.al` reads never pile up listeners on it.

## 3. Derived state

`NotifierRef` / `NotifierRefAsync` compute a value from nodes read through their
own `childRef`:

```dart
late final hint = ((Ref ref) {
  if (valid.value == 0) return '';   // `.value` subscribes this node
  return text.watchRef(ref);          // explicit edge, same result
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
`watch(context)` rebuilds the element that draws the value; `watchRef(ref)` publishes
into another node.

An owner must call `dispose()`: a derived node holds edges on everything it read
and, for the async one, up to one timer. There is no manager that does it for
you (see [8](#8-gotchas)).

## 4. Providers

A provider is a lazily created object identified by `(group, key ?? params)`.
The factory receives the provider's own ref, so it declares the provider's edges
with `watchRef(ref)` on the provider it reads and `watchRef(ref)` on a notifier. `ProviderBase` is the exception: the factory gets the ref, but
the instance is constructed without it, so the instance cannot reach that ref.
Inside the instance a controller reads through its own `ref`, which lives
exactly as long as the object and never rebuilds it. Dependencies that should
rebuild the provider belong in the factory; a controller that only needs to
*react* owns a `Ref(onChanged: ...)`.

The constructor body is **not** a read scope: a factory creates objects and runs
their constructors, so a bare `.value` there is a plain read and records nothing
— `watchRef(ref)` is the only way a provider gains an upstream edge.

```dart
final class SettingController extends ProviderBase {
  SettingController(this.flag, this.ref);
  final ValueNotifierRef<bool> flag;
  final Ref ref;
  static final provider = InstanceCreator(
    (ref) => SettingController(Flag.provider.watchRef(ref), ref),
  );
}

final class ConfigController extends ProviderBase {
  ConfigController() {
    settings = SettingController.provider.watchRef(ref).value;
  }
  late final SettingController settings;
  static final provider = InstanceCreator((ref) => ConfigController());
}
```

A value provider can depend on another provider, or on a notifier:

```dart
final derived = InstanceCreator<int>(
  (ref) => Other.provider.watchRef(ref).value * count.watchRef(ref),
);
```

A factory that declares no edge has no use for the ref, so it can skip it —
`InstanceCreator<T>.withoutRef(T Function())`, and for the parameterised
form `InstanceCreatorParams<T, P>.withoutRef(T Function(P params))`, where the
params still pick the cache key. The provider then never rebuilds itself; what
its methods read later goes through `watchProvider(this)` or `read()`.

### Node products

When `T` is a live node (a `RefListenableMixin`: `NotifierRef`, `NotifierRefAsync`,
`ValueNotifierRef`, `ValueListenableRef`, and anything built on them), the slot
is a per-key holder with the same lifecycle as a value slot — see §5. The one
difference is that it never rebuilds a node that is still on it: a node owns its
change graph and recomputes itself, so replacing it would only change its
identity. Holding and closing are shared with value slots: while one owner is
mounted the node stays, and when the last one goes the slot closes at the end of
that turn (§5).

```dart
final storage = InstanceCreatorParams<ValueNotifierRef<int>, String>(
  (ref) => ValueNotifierRef(load(ref.params)),
);

storage.watchRef(ref, 'volume').value.watchRef(ref); // 取缓存 + 订阅
```

What that means in practice:

- a node read inside the factory only feeds the initial value: the edges the
  factory recorded are dropped when it returns, and `..watchRef(ref)` on the product
  stays inert instead of recreating the node on every change;
- `refresh()` on such a creator only logs and returns — the product rebuilds
  itself, so publish through the node (`node.refresh()` forces one notify);
- once the slot closes, the next read builds a **new** node from the same factory,
  so a place that keeps a node around must also keep a ref on it
  (`watchRef` / `watchNode`); a node read through a ref that has since gone keeps working
  on its own, it is just no longer the one the slot hands out;
- closing the slot does not dispose the node — an outside holder keeps working on
  it. A value slot retires the object it drops if it is a `ProviderBase`
  (`onDispose`, `close`, its own `ref`) and only drops anything else; a node slot
  drops it either way;
- `ProviderBase` is **not** a node: it keeps the rebuild lifecycle,
  `onInit`/`onDispose`, and the close path.

### Reading a provider

| where | call | returns |
| --- | --- | --- |
| a widget that owns a ref (`.ns` provider builder) | `SettingController.provider.watchRef(ref)` | `SettingController` |
| a widget that just needs the value | `SettingController.provider.watch(context)` | `SettingController` |
| inside a provider factory | `SettingController.provider.watchRef(ref)` | `SettingController` |
| inside a `ProviderBase` method | `SettingController.provider.watchProvider(this)` | `SettingController` |
| no edge at all | `SettingController.provider.read()` | `SettingController` |

Every one of them builds the instance on first use and returns it directly.
`value()` is the exception: it only peeks at an instance that is already ready
and never creates one.

`watch(context)` mounts the **element itself** as the owner: the provider holds
it weakly, a change marks it for a rebuild, and the edge goes away with the
element. Nothing else keeps the provider alive, so it closes at the end of the
turn in which that element unmounted.

### Cache keys

Every read takes `group` / `key` on the side; with parameters the params comes
first, and `key` wins over it in the cache key:

```dart
final profileCreator =
    InstanceCreatorParams<ProfileController, String>(ProfileController.new);

profileCreator.watchRef(ref, 'abc');                  // cache key: (null, 'abc')
profileCreator.read('abc');                       // one-shot read
profileCreator.value('abc');                      // peek, never builds
profileCreator.watchRef(ref, 'abc', group: 'editor'); // (editor, 'abc')
profileCreator.watchRef(ref, 'abc', key: 'shared');   // (null, 'shared')
```

Two params can share one instance by passing the same `key`, and `group` keeps
unrelated uses of the same params apart.

No read hands back a handle: it returns the instance itself, and the slot keeps
owning it (see [5](#5-lifecycle)).

### Cycle detection

`_runCreatorFactory` keeps a `List<CreationFrame>` in the zone. Asking for a
provider that is already on the list throws `CircularDependencyError` with a
stack of `provider + call position` (the first frame outside `flutter_nop` is
kept, and in release mode the position is omitted). Accessing a provider that
was cached but has not finished creating throws `ProviderNotReadyError` instead —
that is the async-factory case.

## 5. Lifecycle

A provider instance is created on first access and lives in the creator's cache.

- **One kind of reader: the owner.** `RefListenableMixin._weakRefs` is a single
  map, `AttachKey → WeakReference<Object>`. The key is `identityHashCode(owner)`
  (the same `AttachKey` the old manager used), so one owner reading a provider
  through two different refs is one edge; the value never pins the owner, and a
  `Finalizer` drops the entry when the owner is collected without disposing it.
- **Registration is typed.** Each `watch*` method calls the matching private
  attach path: `watch(context)` mounts the element context, `watchRef(ref)` goes
  through `Ref.dependOn`, `watchProvider(owner)` is handled by `CreatorMixin`
  and mounts the owner slot, while `watchNotifier` / `watchNode` mount those
  explicit owner kinds. A provider never stores a callback: how to tell the
  owner is decided by the owner's type (§6).
- **No identity, no edge.** `String`, `num`, `bool` and records cannot be
  weakly held, so mounting one only counts as a read (`onTempRead()`).
- **`Ref.temp()` / `read()`** register nothing; they are one-shot reads.

There is one state on the holder — an object is on the slot, or it is not — and
every change of the dependent set funnels through `_syncSlot`:

| dependents | what happens |
| --- | --- |
| at least one | any pending close is cancelled |
| none | the slot closes at the end of the current turn (`_scheduleClose`) |

The close is deliberately **not** synchronous: `NotifyScopeElementMixin`
detaches every edge before each rebuild and takes them back inside the same
build, so a momentary zero is normal. It is also not a timer: a five second
window after the last reader left would keep a `Timer` alive and fail any widget
test that tears the tree down. Only one-shot reads arm a timer — `onTempRead()`
restarts the `grace` (5s) countdown, so `read()` hands back the same object for
`grace` after the last read.

A dependency change compares before it cascades. `markNeedsRecreate()` drops the
object on the spot when no reader is registered at all (there is nobody to tell
and the cache entry is stale, so the next read builds a fresh one); otherwise it
rebuilds once and compares the result with the object that was on the slot: when
the factory hands back the same object (`identical`) or an equal one (`==`), no
dependent is notified. Every mounted owner is told, and since all of them are
weak they all have to rebuild on the new object.
A `ProviderBase` rebuilds like any other object. If the factory hands back the
same instance the shortcut still applies; a new instance replaces the old one,
and the old one is retired on the spot: `onDispose`, then the edges it kept
through `watchProvider(this)` are dropped. So its readers always end up on the object
that is currently in the slot.

- GC only edits the dependent set. When an owner is collected its edge is gone
  already, the finalizer just removes the dead entry; whether a provider closes
  is driven by `mount` / `unmount` and the one-shot timers, never by a
  collection — which is also what makes the lifecycle testable without waiting
  for a GC.
- One `Finalizer` per provider, `detach`-ed with the same weak handle that sits
  in the map, so `_drop` / `unmount` release the attachment instead of leaving a
  dead entry behind. `_clearDependents()` detaches every handle when the slot
  closes.
- Reads never create through the lifecycle helpers: `_peek` returns the
  reachable object or `null`, so the dispose path cannot run a factory for an
  object nobody asked for. `_build` refuses to run on a closed slot, and a read
  that lands on a closed slot delegates back to the creator.
- `ProviderBase` hooks: `onInit`, `onRefresh`,
  `onStartTimer` / `onStopTimer` (a one-shot grace window opened / closed),
  `onDispose`.
- Hooks only run while the object is reachable, so `onDispose` always runs on a
  live object.
- `ProviderBase.mounted` reports whether the object still belongs to a live
  instance.

### Who owns a ref

`Ref` is the handle itself, so there is one type and one question — who holds it.

| build it as | the edge lives | who closes it |
| --- | --- | --- |
| `Ref()` | as long as you keep the ref | you (`dispose()`), or GC |
| `Ref(onChanged: f)` | same, and a change also runs `f` | same |
| `Ref.temp()` | not at all — one-shot read | nobody |
| `RefParams(params: p)` | as long as the factory's ref lives | the node that owns it |

Two consequences worth knowing:

- the same ref read twice is **one** edge, keyed by `AttachKey(ref)`. Disposing
  it drops every edge it holds; read again to get them back;
- a change reaches the ref, and the ref decides what that means: `invalidate()`
  notifies its listeners and runs `onChanged`. A ref with neither — a bare
  `Ref()` mounted as a reader — keeps the object alive and rebuilds nothing.

A ref you construct is yours to `dispose()`: it drops its edges and tells the
providers one reader is gone. Internal refs do the same through
`_detachProviders` → `_unmount` — there is no separate close path, and a second
call is a no-op.

### Page scope: `ProviderContainer`

Without a scope, a provider slot closes when its dependent set reaches zero,
and the slot holds that set weakly. That only works while every reader is owned
from the outside. If the provider product itself strongly holds a `Ref` that is
mounted on its own slot — for example a product stores a `Ref` in a field and
calls `provider.watchRef(ref)` on itself — the graph becomes:

```
creator cache -> slot -> product -> Ref -> slot
```

The slot's weak entry points at a `Ref` that the product keeps reachable, so it
is never collected, `hasDependents` is never false, and neither the slot, the
product, nor `onDispose` is ever released. GC cannot break this cycle because
the product is rooted by the creator cache.

`ProviderContainer` gives the page a deterministic lifetime instead:

```dart
ProviderContainer(
  child: Builder(
    builder: (context) {
      // watch(context) attaches the provider slot to this container's manager;
      // internal dependency edges do not add a separate reference count.
      return Text('${CartSummary.provider.watch(context).total}');
    },
  ),
)
```

A slot records every external manager that references it and only closes once
the last one is disposed. The manager's back-reference is strong, while the
slot's reader set (`_weakRefs`) keeps only notification and invalidation edges.
There are at most two layers: the top-level `ProviderContainer`/`.ns` manager
manages slots, and `ContainerManagedMixin._owners` on an owner slot records the
provider slots it watches through `CreatorMixin.watchProvider(this)`. Those second-level
slots do not count as container references; they are synced into one of the
owner slot's managers. `ProviderBase` does not own or release those objects:
the slot lists/unmounts its read edges when the slot itself closes. A cycle
between providers therefore no longer pins either one once the container is
gone. Reads outside any `ProviderContainer` keep the dependent-driven
lifecycle, so a `Ref` buried in an unmanaged product still has to be avoided;
when a page scope is present, never hand-own that ref instead.

Every `.ns` element also owns a `ContainerManager` and wraps its built child in
a `ProviderContainerScope`. Reads through the `.ns` element itself or any
descendant context below it attach to that manager, and unmounting the `.ns`
disposes it. A `.ns` inside a `ProviderContainer` therefore has its own local
scope, while a slot read from both scopes stays alive until both are gone.

### Internal reads and `watch(BuildContext)`

`watch(context)` attaches the slot to the nearest `ProviderContainer.maybeOf`
when the reader is a `BuildContext`. A `NotifyScopeElementMixin` returns its
own manager, and its built child is wrapped in a `ProviderContainerScope` so
descendant contexts resolve the same manager. Inside a `.ns` builder the
element's `ownRef` is the notification reader, while the context still
determines the container. `read()` inside that element scope attaches the same
way without subscribing the element; outside a container it still releases
after `grace`. `watchRef(ref)` only registers a dependency edge and never attaches
a container. `creator.watchProvider(this)` inside a `ProviderBase` adds the dependency
slot to the owner slot's `_owners`; that second-level slot is synced into one of
the owner slot's `_managers` and does not add a separate container reference.
`ProviderBase` only declares the read; the slot manages the owned list when it
closes.

## 6. Refresh and invalidate

Two different things, and only one of them is about providers:

```dart
SettingController.provider.refresh();         // rebuild that one provider
InstanceManager.refresh();                    // rebuild every live instance
node.refresh();                               // publish the node again
ref.invalidate();                             // tell the ref's own listeners
```

`ref.invalidate()` notifies the ref's own listeners and calls its optional
`onChanged`; it never reaches the providers this ref read — a read is only an
edge the provider uses to push changes back.

A provider tells its owners by **type**, in `RefListenableMixin._invalidate` —
the job the deleted manager used to do through a ticket ref:

| owner | what happens |
| --- | --- |
| `RefNodeMixin` (a node's `childRef`) | `handleInvalidated()` |
| `Element` / `State` (mounted) | `markNeedsBuild()` |
| `Rebuildable` (mounted) | `markNeedsBuild()` |
| `Ref` | `invalidate()` → listeners + `onChanged` |
| `ProviderBase` | ignored — not a node reader; a `ProviderBase` only participates through `CreatorMixin.watchProvider`, and the factory owns the rebuild |
| `ChangeNotifier` with listeners | `notifyListeners()` |
| anything else | ignored |

The dispatch never throws: an exception is logged, so one broken owner cannot
stop the rest of the loop.

`node.refresh()` is the node-side counterpart: a plain notifier republishes the
value it already has, a computed node recomputes first — it clears the dirty
flag, so a node that is already dirty or sitting in its error state still runs
once — and both end in the same publish. Like `invalidate`, it never reaches the
providers the node read.

`creator.refresh()` / `handle.refresh()` is the only call that forces a provider
to rebuild. `_ProviderInstance.refresh()` runs `onRefresh` on the live object
first, then goes through `handleInvalidated`, i.e. the same path an upstream
change takes: rebuild, compare ([recreateUnchanged]), notify the readers. A node
product is never rebuilt — the node owns its own graph.

`InstanceManager.refresh()` is the global form: every creator whose cache holds
an instance rebuilds them once. A creator joins the registry when its cache
becomes non-empty and leaves when the last slot is dropped, so an idle creator
is not walked.

## 7. Routes

`ProviderContainer` is a widget-level lifetime scope, not a route manager: it
has no relation to `ModalRoute` and can wrap any subtree (a page body, a tab,
or an app-level shell). A `BuildContext` read below it attaches the provider
slot to its `ContainerManager`, which keeps the slot alive until the container
is unmounted; when several containers reference the same slot, it closes when
the last one is gone. Outside any container the old element/ref driven behavior
is unchanged, so "rebuild the whole screen" is still not a provider operation to
begin with. A subtree that has to be re-read wholesale re-keys its elements or
rebuilds from its own state; nothing in this layer fans out per route.

What is left of the route side is not about providers: `MaterialIgnorePage.wrap`
puts the route's child inside a `RouteQueueEntryScope`, so the subtree can find
the entry and its `ModalRoute` without walking up, and an optional restoration
scope carries the bucket down.

## 8. Gotchas

- **Reading `.value` subscribes only inside an element build.** A `.ns` builder
  pushes its ref for the duration of one synchronous call; anywhere else
  `.value` is a plain read, including inside a provider factory or a node
  builder. Use `provider.watchRef(ref)` (or `notifier.watchRef(ref)`) to spell the edge
  out — it registers exactly that ref — and `provider.read()` when even that must
  not subscribe.
- `watch` returns the object itself: `creator.watchRef(ref)` hands back the instance
  the slot owns, `notifier.watchRef(ref)` hands back the notifier's value.
- `AList` / `AMap` mostly publish unconditionally — `addAll([])`, a no-op
  `sort()` or a `removeWhere` that matches nothing still triggers rebuilds —
  while the comparing mutators stay silent (see [2](#2-notifiers)). The no-op
  publish is deliberate: calling a mutator is also how an owner forces a
  refresh from the outside.
- A `Ref` you build yourself is still yours to `dispose()`; the ones created by
  `.ns` and `RouteNode` are closed by their owners (see §5). A provider no longer holds a ref, so it cannot lend one to another
  provider; use a notifier as the shared source.
- A derived `NotifierRef` has no owner: call `dispose()` when the object that
  declared it goes away, or its edges and retry timer outlive it.
- `watch` / `read` / `watch` build on first use; `value()` never builds.
- `creator.value()` returns `null` while the instance is being created or after a
  failed creation; it never throws `LateInitializationError`.
- `getError` / `value` look the instance up by `(group, key ?? params)`; pass the
  same `key` you read with.
- `watch(context)` mounts the element as a weak owner: the provider is not
  pinned, the element does rebuild when the provider changes, and the provider
  closes at the end of the turn in which that element unmounts.
- Nothing keeps a provider alive on your behalf. While an element is mounted the
  slot stays, so a screen that reads a provider in a widget vanishes with it —
  hold it from a longer-lived owner when the state has to outlive the widget.
- `watch(context)` / `watchRef(ref)` (plus the explicit `watchProvider` /
  `watchNotifier` / `watchNode` owners) are the only way to be told. Arbitrary
  objects are rejected by the typed API instead of creating a useless weak edge.
  A watched node created inline such as `(0.val).watch(context)` still has no
  external reference — it is recreated with fresh state every build, and its
  old edges die with it. Keep both the node and the owner alive outside the
  build (§5).
- A `dispose()`d `Ref` is closed for good: it cannot be reattached to a provider
  or reused as a reader.
- **A watched object that strongly references its own reader is never
  released.** If the product kept by a slot also keeps the `Ref` mounted on that
  slot (a field, a holder object, etc.), `creator cache -> slot -> product -> Ref
  -> slot` is a rooted strong cycle: the weak edge stays alive, `hasDependents`
  never drops to zero, and neither the product nor its `onDispose` is ever
  released. Keep refs owned by an outside owner and `dispose()` them.
