# change_notifier

A small reactive layer on top of `ValueNotifier`: **nodes** that hold a value and
the readers watching it, **scopes** that rebuild an element when a node changes,
and **providers** that build a cached object lazily and dispose it once nothing
reads it.

A read subscribes only inside an **element build**, which is the one place a
read scope is pushed: the `.ns` element pushes its own ref for one synchronous
builder call, and `.value` inside that call records the edge. Everywhere else a
read is a plain read — a factory and a node builder create objects and run their
constructors, so the edges they want are written with `watch(ref)` / `watch(ref)`, and
`watch(context)` names the element explicitly.

Everything described here lives in `lib/src/change_notifier/`.

| Piece | File | Responsibility |
| --- | --- | --- |
| `ValueNotifierRef` / `ValueListenableRef` / `AList` / `AMap` | `value_notifier.dart`, `notifier_list.dart`, `notifier_map.dart` | observable state |
| `NotifierRef` / `NotifierRefAsync` | `notifier.dart` | derived (computed) state |
| `NotifyScope` (`.ns`) | `notify_scope.dart` | the element that owns a `ProviderRef` and rebuilds |
| `RefListenableMixin` / `RefNodeMixin` | `ref.dart`, `ref_node.dart` | dependents, cascade, the node's own `childRef` |
| `ProviderMixin` + `_InstanceSlotMixin` + `_ProviderInstance` | `provider.dart` | instance lifetime on the provider side |
| `CreatorMixin` / `InstanceCreator` / `InstanceCreatorParams` | `provider_creator.dart` | cache + factory + read API + cycle detection |
| `InstanceManager` | `provider_creator.dart` | registry of live creators, global refresh |
| `ProviderMixin` / `ProviderBase` | `provider.dart`, `provider_base.dart` | read API of one instance, and the base class objects get |
| `CreationFrame` / `CircularDependencyError` / `ProviderNotReadyError` | `provider_error.dart` | creation cycle detection and errors |
| `Ref` / `WeakRef` / `ProviderRef` / `AttachRef` / `TempRef` | `ref.dart` | the reader handle |
| `ProviderContainerManager` | `provider_container.dart` | invalidate fan-out per subtree / globally |

Contents: [1 reading](#1-reading) · [2 notifiers](#2-notifiers) ·
[3 derived](#3-derived-state) · [4 providers](#4-providers) ·
[5 lifecycle](#5-lifecycle) · [6 refresh and invalidate](#6-refresh-and-invalidate) ·
[7 containers](#7-containers-and-routes) · [8 gotchas](#8-gotchas)

## 1. Reading

Inside an element build (see [§2](#value-and-its-scope)) `.value` already
subscribes. The explicit forms name the reader when you want to be sure, or when
the read happens outside a build:

| how | returns | registers |
| --- | --- | --- |
| `node.value` | the value | yes — inside an element build only |
| `node.watch(obj)` | the value | yes — `obj` names the reader |
| `provider.watch(obj)` | the instance | yes — `obj` names the reader |

`watch(obj)` is the explicit form everywhere: on a notifier (`ValueNotifierRef`,
`AList`, `AMap`) and on a derived node it returns the current value, on a
provider the instance. The reader is whatever `attach` resolves `obj` to — a
`BuildContext` gives the element's own ref, a `Ref` is used as is — so one call
covers a widget (`watch(context)`), a factory (`watch(ref)`) and a `ProviderBase`
(`watch(selfRef)`). It records exactly that ref, never the scope that happens to
be reading.

```dart
final count = 0.val;                       // ValueNotifierRef<int>

count.value;                               // read + edge to the current scope
count.watch(ref);                          // read + edge to whoever owns ref
Text('${count.watch(context)}');           // read + this element rebuilds
```

`.ns` takes three builder shapes:

| builder | extension | result |
| --- | --- | --- |
| `Widget Function()` | `NsPlainExt` | `Ns.plain` |
| `WidgetBuilder` | `NsContextExt` | `Ns.context` |
| `ProviderCallback` | `NsBuilderExt` | `Ns` |

All three are the same read scope: the element pushes its own `ProviderRef`
while the builder runs, so `.value` inside subscribes that element. Only the
signature differs — the `ProviderCallback` shape also receives the ref.

```dart
Widget buildCounter() {
  return (context, ref) {
    final controller = Counter.provider.watch(ref).value;
    return Text('${controller.count.watch(ref)}');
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
is just a read and subscribes nothing. The refs are the same ones `watch(ref)`
and `watch(context)` use, so the styles mix: `.value` for a scoped read,
`watch` / `watch` to be explicit. There is no opt-out getter — to read without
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
  return text.watch(ref);             // explicit edge, same result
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
`watch(context)` rebuilds the element that draws the value; `watch(ref)` publishes
into another node.

An owner must call `dispose()`: a derived node holds edges on everything it read
and, for the async one, up to one timer. There is no manager that does it for
you (see [8](#8-gotchas)).

## 4. Providers

A provider is a lazily created object identified by `(group, key ?? params)`.
The factory receives the provider's own ref, so it declares the provider's edges
with `watch(ref)` on the provider it reads and `watch(ref)` on a notifier. `ProviderBase` is the exception: the factory gets the ref, but
the instance is constructed without it, so the instance cannot reach that ref.
Inside the instance a controller reads through its own `ref`, which lives
exactly as long as the object and never rebuilds it. Dependencies that should
rebuild the provider belong in the factory; a controller that only needs to
*react* owns a `Ref.providerRef(onChanged: ...)`.

The constructor body is **not** a read scope: a factory creates objects and runs
their constructors, so a bare `.value` there is a plain read and records nothing
— `watch(ref)` is the only way a provider gains an upstream edge.

```dart
final class SettingController extends ProviderBase {
  SettingController(this.flag, this.ref);
  final ValueNotifierRef<bool> flag;
  final Ref ref;
  static final provider = InstanceCreator(
    (ref) => SettingController(Flag.provider.watch(ref), ref),
  );
}

final class ConfigController extends ProviderBase {
  ConfigController() {
    settings = SettingController.provider.watch(ref).value;
  }
  late final SettingController settings;
  static final provider = InstanceCreator((ref) => ConfigController());
}
```

A value provider can depend on another provider, or on a notifier:

```dart
final derived = InstanceCreator<int>(
  (ref) => Other.provider.watch(ref).value * count.watch(ref),
);
```

A factory that declares no edge has no use for the ref, so it can skip it —
`InstanceCreator<T>.withoutRef(T Function())`, and for the parameterised
form `InstanceCreatorParams<T, P>.withoutRef(T Function(P params))`, where the
params still pick the cache key. The provider then never rebuilds itself; what
its methods read later goes through its own `ProviderBase.selfRef` or `read()`.

### Node products

When `T` is a live node (a `RefListenableMixin`: `NotifierRef`, `NotifierRefAsync`,
`ValueNotifierRef`, `ValueListenableRef`, and anything built on them), the slot
is a per-key holder with the same lifecycle as a value slot — see §5. The one
difference is that it never rebuilds a node that is still on it: a node owns its
change graph and recomputes itself, so replacing it would only change its
identity. Holding, demoting and closing are shared, so a strong ref pins the
node, one grace window (5s) after the last strong ref it moves to the weak slot,
and one grace after nobody reads through it the slot closes.

```dart
final storage = InstanceCreatorParams<ValueNotifierRef<int>, String>(
  (ref) => ValueNotifierRef(load(ref.params)),
);

storage.watch(ref, 'volume').value.watch(ref); // 取缓存 + 订阅
```

What that means in practice:

- a node read inside the factory only feeds the initial value: the edges the
  factory recorded are dropped when it returns, and `..watch(ref)` on the product
  stays inert instead of recreating the node on every change;
- `refresh()` on such a creator only logs and returns — the product rebuilds
  itself, so publish through the node (`node.refresh()` forces one notify);
- once the slot closes, the next read builds a **new** node from the same factory,
  so a place that keeps a node around must also keep a ref on it
  (`watch`/`watch`); a node read through a ref that has since gone keeps working
  on its own, it is just no longer the one the slot hands out;
- closing the slot does not dispose the node — an outside holder keeps working on
  it. A value slot retires the object it drops if it is a `ProviderBase`
  (`onDispose`, `close`, its own `ref`) and only drops anything else; a node slot
  drops it either way;
- `ProviderBase` is **not** a node (`StrongProviderBase` is the one that adds
  `StrongNotifierMixin`): it keeps the rebuild lifecycle, `onInit`/`onDispose`,
  and the grace timers.

### Reading a provider

| where | call | returns |
| --- | --- | --- |
| a widget that owns a ref (`.ns` provider builder) | `SettingController.provider.watch(ref)` | `SettingController` |
| a widget that just needs the value | `SettingController.provider.watch(context)` | `SettingController` |
| inside a provider factory | `SettingController.provider.watch(ref)` | `SettingController` |
| inside a `ProviderBase` method | `SettingController.provider.watch(selfRef)` | `SettingController` |
| no edge at all | `SettingController.provider.read()` | `SettingController` |

Every one of them builds the instance on first use and returns it directly.
`value()` is the exception: it only peeks at an instance that is already ready
and never creates one.

`watch(context)` reads through the element's `AttachRef`: a **strong** ref the
[`ProviderContainerManager`] owns and disposes with the element, so the provider
lives as long as the element does, and a change to it marks the element for a
rebuild.

### Cache keys

Every read takes `group` / `key` on the side; with parameters the params comes
first, and `key` wins over it in the cache key:

```dart
final profileCreator =
    InstanceCreatorParams<ProfileController, String>(ProfileController.new);

profileCreator.watch(ref, 'abc');                  // cache key: (null, 'abc')
profileCreator.read('abc');                       // one-shot read
profileCreator.value('abc');                      // peek, never builds
profileCreator.watch(ref, 'abc', group: 'editor'); // (editor, 'abc')
profileCreator.watch(ref, 'abc', key: 'shared');   // (null, 'shared')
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

- **Weak readers**: a ref without an owner (`WeakRef`, a handle) is stored as a
  `WeakReference` in `_weakRefs`, so it never pins a provider;
  `_weakRefFinalizer` drops the entry once that ref is collected.
- **Strong readers**: a ref with an owner (`ProviderRef`, `AttachRef`,
  `StrongRef`) is held in `_strongRefs` and pins the object until it is disposed;
  `_strongRefFinalizer` drops the entry when the owner is collected without
  disposing it. A provider with a strong ref is neither demoted nor closed.
- **`Ref.tempRef()`**: registers nothing. It still counts as a read — see the
  timers below.

`RefListenableMixin` owns both sets, keyed by `Ref._cacheKey`.
`_InstanceSlotMixin` owns the holder, which is always in exactly one state:

| state | invariant | entered by |
| --- | --- | --- |
| `_Hold.none` | no object, slot still open | `_build`, `_onWeakCollected`, `_promote` or `_becomeWeak` of a value the weak slot cannot take |
| `_Hold.strong` | `_strongSlot` holds it, kept alive | `_init` (value slot) / `_adopt` (node slot), `_promote` |
| `_Hold.weak` | `_weakSlot` holds it; only `_weakFinalizer` sees it die | `_becomeWeak` |

Every change of the dependent set funnels through `_syncSlot`:

| dependents | what happens |
| --- | --- |
| at least one strong ref | both countdowns are cancelled, and a demoted object is promoted back from `_weakSlot` |
| only weak readers | `_weakTimer` (`grace`, 5s) → `_becomeWeak()`: move the object from `_strongSlot` into `_weakSlot` and attach `_weakFinalizer` |
| none | `_closeTimer` (`grace`, 5s) → `_dispose()`: drop the cache entry, retiring a `ProviderBase` on a value slot and only dropping a node |

Both countdowns restart from zero on every ref that comes in, a `tempRef` read
included (`onTempRead`): a grace window only expires `grace` after the
last read. Once demoted to `_Hold.weak`, a read hands back the object from the
weak slot while it is still reachable; if it was collected, the next read
rebuilds it.

A dependency change compares before it cascades. `markNeedsRecreate()` drops the
object on the spot when no reader is registered at all (there is nobody to tell
and the cache entry is stale, so the next read builds a fresh one); otherwise it
rebuilds once and compares the result with the object that was on the slot: when
the factory hands back the same object (`identical`) or an equal one (`==`), no
dependent is notified. Every reader is notified — a weak reader cannot pin the
provider, a strong one keeps it alive, and both still have to rebuild on the new
object.
A `ProviderBase` rebuilds like any other object. If the factory hands back the
same instance the shortcut still applies; a new instance replaces the old one,
and the old one is closed on the spot: `close()`, `onDispose`, then its own `ref`
drops the edges it read through. So its readers always end up on the object that
is currently in the slot.

- GC only empties the weak slot. `_onWeakCollected(gen)` clears `_weakSlot` and
  closes the slot only when nothing depends on it any more; whether a provider
  closes is timer-driven, never GC-driven, which is also what makes the
  lifecycle testable without waiting for a collection.
- Each attach builds its own `Finalizer`, closing over the generation
  `_generation` (bumped by every `_build`), so a callback from an older object
  returns without touching the current one. `_build` detaches before it
  replaces the object, for the same reason.
- Reads never create through the lifecycle helpers: `_peek` returns the
  reachable object or `null`, so the dispose path cannot run a factory for an
  object nobody asked for. `_build` refuses to run on a closed slot, and a read
  that lands on a closed slot delegates back to the creator.
- `ProviderBase` hooks: `onInit`, `onRefresh`,
  `onStartTimer` / `onStopTimer` (a grace window opened / closed), `onDispose`.
- Hooks only run while the object is reachable, so `onDispose` always runs on a
  live object. Nothing keeps a copy of the object alive, so the finalizer is
  free to fire.
- `ProviderBase.mounted` reports whether the object still belongs to a live
  instance.

### Who owns a ref

`Ref` itself is abstract; build one with `Ref.weakRef()`, `Ref.providerRef(...)`
or `Ref.tempRef()`. Every ref is weak as a dependent: it never keeps a provider
alive.

| ref | created by | who closes it |
| --- | --- | --- |
| `WeakRef` | `Ref.weakRef()` | nobody, the entry goes away with the ref |
| `ProviderRef` | `.ns` provider builder, `ProviderBase.selfRef` | its owner, see below |
| `AttachRef` | `creator.watch(context)` | the element / its finalizer |

`ProviderRef` has a lifetime, but only for **invalidate registration** and for
telling its owner to rebuild; it does not pin a provider:

- `.ns` provider builder → the element calls `clearListeners()` before every
  rebuild and `dispose()` on unmount, so a builder that stops reading a provider
  drops its edge;
- `ProviderContainer` → its `State.dispose`;
- `ProviderBase.ref` → the instance's `_dispose`; it carries no `onChanged`, so
  it never rebuilds the instance.

A `Ref` you construct yourself is yours to `dispose()`: that drops its dependency
edges and tells the provider one reader is gone. Owners call exactly the same
`dispose()` — there is no separate close path, and a second call is a no-op.

## 6. Refresh and invalidate

Two different things, and only one of them is about providers:

```dart
SettingController.provider.refresh();         // rebuild that one provider
InstanceManager.refresh();                    // rebuild every live instance
node.refresh();                               // publish the node again
ref.invalidate();                             // rebuild the element this ref owns
ProviderContainerManager.global.invalidateAll(); // every element in the scope
```

`ref.invalidate()` is the same thing every ref does when an upstream changes:
notify its listeners, rebuild the element it is attached to, and — for a
`ProviderRef` — call its `onChanged`. It never reaches the providers this ref
read; a read is only an edge the provider uses to push changes back.

`invalidateAll()` is the bulk form: a `ProviderContainer` subtree re-reads its
whole screen without touching any provider object.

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

## 7. Containers and routes

`ProviderContainer` creates a `ProviderContainerManager` for its subtree and
registers it to the global one; `ProviderContainerManager.of(context)` finds it.
A ref picks its manager in `ProviderRef.resolveManager`: container scope →
global. `ProviderContainerMixin.of` is the one place that resolution happens,
so `creator.watch(context)` and a `ProviderRef` always land on the same manager.

Registration itself is `ProviderContainerMixin.attachManager` / `detachManager`
on either side: a `ProviderRef` or a nested manager hands itself to a manager
(`_addContainer`), and leaves again on `dispose()`, which `ProviderRef` and
`ProviderContainerManager` override as `detachManager(); super.dispose();`.

A route gets its own manager from its page: `MaterialIgnorePage.wrap` puts the
route's child inside a `ProviderContainer` labelled with `entry.path`, so a whole
screen rebuilds through `invalidateAll()` without touching providers.
`RouteQueueEntryScope` carries the entry and the `ModalRoute` down that subtree.

## 8. Gotchas

- **Reading `.value` subscribes only inside an element build.** A `.ns` builder
  pushes its ref for the duration of one synchronous call; anywhere else
  `.value` is a plain read, including inside a provider factory or a node
  builder. Use `provider.watch(ref)` (or `notifier.watch(ref)`) to spell the edge
  out — it registers exactly that ref — and `provider.read()` when even that must
  not subscribe.
- `watch` returns the object itself: `creator.watch(ref)` hands back the instance
  the slot owns, `notifier.watch(ref)` hands back the notifier's value.
- `AList` / `AMap` mostly publish unconditionally — `addAll([])`, a no-op
  `sort()` or a `removeWhere` that matches nothing still triggers rebuilds —
  while the comparing mutators stay silent (see [2](#2-notifiers)). The no-op
  publish is deliberate: calling a mutator is also how an owner forces a
  refresh from the outside.
- A `Ref` you build yourself is still yours to `dispose()`; the ones created by
  `.ns`, `RouteNode` and `ProviderContainer` are closed by their owners (see
  §5). A provider no longer holds a ref, so it cannot lend one to another
  provider; use a notifier as the shared source.
- A derived `NotifierRef` has no owner: call `dispose()` when the object that
  declared it goes away, or its edges and retry timer outlive it.
- `watch` / `read` / `watch` build on first use; `value()` never builds.
- `creator.value()` returns `null` while the instance is being created or after a
  failed creation; it never throws `LateInitializationError`.
- `getError` / `value` look the instance up by `(group, key ?? params)`; pass the
  same `key` you read with.
- `watch(context)` attaches a weak `AttachRef`: the provider is not pinned, but
  the element does rebuild when the provider changes.
- A `dispose()`d `Ref` is closed for good: it cannot be reattached to a provider
  or reused as a reader.
