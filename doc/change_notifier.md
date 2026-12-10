# change_notifier

A small reactive layer on top of `ValueNotifier`: **notifiers** that register
themselves automatically, **scopes** that rebuild when they change, and
**providers** that form a lazy dependency graph with cycle detection, weak
readers and automatic disposal.

Everything described here lives in `lib/src/change_notifier/`.

| Piece | File | Responsibility |
| --- | --- | --- |
| `ValueNotifier` wrappers | `notifier_scope.dart`, `notifier_list.dart`, `notifier_map.dart` | observable state |
| `NotifyScope` / `Cs` | `notifier_scope.dart` | the element that owns a zone and rebuilds |
| `AlScope` / `AlScopeAsync` | `notifier_scope.dart` | derived (computed) notifiers |
| `ProviderMixin` + `_ProviderInstance` | `provider.dart` | dependency bookkeeping on the provider side |
| `CreatorMixin` / `InstanceCreator` | `provider.dart` | cache + factory + cycle detection |
| `Ref` / `WeakRef` / `StrongRef` / `ProviderRef` | `ref.dart` | the reader handle |
| `ProviderContainerManager` | `ref.dart` | refresh fan-out per subtree / globally |
| `RouteNode` | `route_node.dart` | one ref (container) per route |

## 1. The zone trick

`NotifyScope` runs its builder inside `runZoned(..., zoneValues: {NotifierMixin: WeakReference(element)})`.
Reading a notifier inside that builder calls `autoListen()` → `NotifierMixin.startListen`,
which registers `markDirty` as a listener on the notifier. When the notifier
changes, `markDirty` → `markNeedsBuild()` → the scope rebuilds, and
`performRebuild` clears the old listeners before the next build.

The zone value is a `WeakReference` on purpose: a zone outlives its builder as
long as any future, timer or subscription created in it is still pending, and a
strong value would keep that element (or provider instance) alive until the
async work ends.

That is why a notifier must be **read through `.value`** (or `.al` / `.aList` /
`.aMap`, which call `autoListen()` too). Reading `target.value` directly bypasses
the registration.

```dart
final count = 0.val; // AutoValueNotifier<int>

Widget buildCounter() {
  return () {
    return Text('${count.value}'); // registers, rebuilds on change
  }.cs;
}
```

`.cs` exists for three shapes:

| builder | extension | result |
| --- | --- | --- |
| `Widget Function()` | `CsExt` | `Cs` |
| `WidgetBuilder` | `CsContextExt` | `Cs.context` |
| `Widget Function(BuildContext, ProviderRef)` | `CsContextProviderExt` | `Cs.provider` |

## 2. Notifiers

```dart
final count = 0.val;          // AutoValueNotifier<int>, init value 0
final maybe = 'x'.valN;       // AutoValueNotifier<String?>
final empty = 'x'.valInitNull; // AutoValueNotifier<String?> with null
final items = <String>[].val; // AList<String>
final index = <String, int>{}.val; // AMap<String, int>
```

`AList` / `AMap` are extension types over `ValueNotifier<List>` / `ValueNotifier<Map>`
that forward the collection API and call `notifyListeners()` after a mutation:

```dart
final items = <String>[].val;
items.add('a');        // notifies
items.removeAt(0);     // notifies
items[0] = 'b';        // notifies
```

Reading `items` (any of its getters) also calls `autoListen()`, so a scope that
lists items rebuilds on every mutation.

Anything that is a plain `Listenable` (`Animation`, `Listenable.merge(...)`,
`ChangeNotifier`) only needs `.al` / `.alisten` to be registered without being
wrapped.

## 3. Derived state

A derived value is a closure mounted on an `AlScopeManager`. The usual owner is
the object itself: let the class `with AlScopeManager`, then its fields mount
`this`.

```dart
final class FormController with AlScopeManager {
  final valid = false.val;
  final text = ''.val;

  // AlScope<String>, owned by this controller.
  late final hint = () {
    if (valid.value) return '';
    return text.value;
  }.mount(this);
}
```

`mount` therefore takes an `AlScopeManager`, and `this` **is** one because the
class mixes in `AlScopeManager`. Every scope mounted on the object is disposed
together, via `disposeScope()` (or `closeScope()` for scopes only).

`ProviderBase` already mixes in `AlScopeManager`, so inside a provider the same
line is just `.mount(this)` — that is the common form in this codebase:

```dart
final class ProfileScriptController extends ProviderBase {
  new _(super.ref);
  static final provider = InstanceCreator(ProfileScriptController._);

  late final scripts = () {
    return SettingsHive.scripts.val.value.values.toList();
  }.mount(this);
}
```

One shared manager exists: `AlScopeManager.global`, for app-wide scopes. A scope
built with a `null` manager registers with nothing, so nothing disposes it but
you.

`AlScope` is itself a `ValueListenable`, so it can be read in another scope.
Batching: `markDirty` only schedules a microtask, so several source changes in
one frame recompute once.

`Future<T> Function()` gets `.mount(manager)` → `AlScopeAsync<T>`, which exposes
`value` (last value), `valueAsync` (a `Future`) and retries with `retryDuration`
on failure:

```dart
late final ipInfo = () async {
  final info = await IpAddr.getIpInfo();
  return info;
}.mount(this, retryDuration: const Duration(seconds: 10));
```

## 4. Providers

A provider is a lazily created object identified by `(group, key ?? params)`.
The factory receives the reader (`Ref`) that caused the creation, so it can read
other providers and record the dependency edges.

```dart
final class SettingController extends ProviderBase {
  SettingController(super.ref);
  static final provider = InstanceCreator(SettingController.new);
}

final class ConfigController extends ProviderBase {
  ConfigController(super.ref)
    : settings = SettingController.provider.get(ref);

  final SettingController settings;
  static final provider = InstanceCreator(ConfigController.new);
}
```

Reading it from a widget:

```dart
Widget buildSettings() {
  return (context, ref) {
    final controller = SettingController.provider.get(ref);
    return Text('${controller.enabled}');
  }.cs; // NotifyScope.provider
}
```

With parameters (`InstanceCreatorParams<T, P>`):

```dart
final profileCreator =
    InstanceCreatorParams<ProfileController, String>(ProfileController.new);

profileCreator.get(ref, 'abc');   // cache key: (null, 'abc')
profileCreator.get(ref, 'abc', group: 'editor'); // (editor, 'abc')
profileCreator.get(ref, 'abc', key: 'shared');   // (null, 'shared')
```

`key` wins over `params` in the cache key, which is how several params can share
one instance.

### Cycle detection

`_createInstance` keeps a `List<CircularType>` in the zone. Asking for a provider
that is already on the list throws `CircularDependencyError` with a stack of
`provider + call position` (the first frame outside `flutter_nop` is kept, and in
release mode the position is omitted). Accessing a provider that was cached but
has not finished creating throws `ProviderNotReadyError` instead — that is the
async-factory case.

## 5. Lifecycle

A provider instance is created on first access and lives in the creator's cache.

- **Strong readers** (`ProviderRef`: `NotifyScope.provider`, `ProviderStateMixin`,
  `RouteNode`, a widget that passed itself as `ref`): the provider is kept alive
  and rebuilt on change.
- **Weak readers** (`Ref.weakRef()`, `WeakRef`, one-shot lookups): they are stored
  as `WeakReference` in `_weakRefs`, so they never keep a provider alive.

The bookkeeping lives in `ProviderMixin` on the provider side: `_strongRefs` is
a `Set<Ref>` of strong readers, `_weakRefs` is keyed by `Ref._cacheKey` and holds
a `WeakReference<Ref>`, and `_weakRefFinalizer` drops the entry once that ref is
collected. A `StrongRef` mirrors the same edges on the reader side in
`StrongRef._providers`, so both ends can walk the graph.

Every change of that set goes through `onDependentsChanged`, which runs two
independent timers, both `afterDispose` (5s):

| timer | started when | what it does |
| --- | --- | --- |
| `_timerRef` | only weak readers are left | `_checkRef()`: move the object from `__instance` into `_reference` and attach `_finalInstance`, so a later GC disposes the instance |
| `_timer` | no readers at all | `_dispose()`: close the object, run its hooks, drop the cache entry |

Going back to a non-weak state (a strong reader arrives, or the last weak one is
removed) cancels `_timerRef` and restores the object from `_reference`, so the
instance and its state survive any read within the grace period.

- `ProviderBase` hooks: `onInit`, `onReCreate` (with `singleInstance = true`),
  `onRefresh`, `onStartTimer` / `onStopTimer` (grace timer), `onDispose`.
- Hooks only run while the object is reachable. On the `_timer` path it is, so
  `onDispose` and `disposeScope()` run. On the finalizer path it has already been
  collected, so both are skipped by design and only the instance and its cache
  entry are cleaned up — no copy of `onDispose` is kept, since holding one would
  pin the object and the finalizer would never fire.

`ProviderBase.mounted` reports whether the object still belongs to a live instance.

### Who owns a ref

A ref's strength decides whether there is a lifetime to manage. `Ref` itself is
abstract; build one with `Ref.weakRef()` or `Ref.strongRef()`.

| ref | created by | pins the provider | who closes it |
| --- | --- | --- | --- |
| `WeakRef` | `Ref.weakRef()` | no — stored as a `WeakReference` | nobody, the entry goes away with the ref |
| `StrongRef` / `ProviderRef` | `Ref.strongRef()`, `ProviderStateMixin`, `NotifyScope.provider`, `RouteNode`, `ProviderContainer`, `ProviderBase.ref` | yes — the provider lives while it does | its owner, see below |

Only strong refs need lifecycle handling, and every one of them already has an
owner that closes it:

- `ProviderStateMixin` → `State.dispose`;
- `NotifyScope.provider` → the element's `unmount`;
- `RouteNode` → `route.completed` (or `NRouter.clear`);
- `ProviderContainer` → its `State.dispose`;
- a provider's own `ref` (the `ProviderRefParams` handed to `ProviderBase`) →
  the instance: `_childRef` is detached before a recreate and closed on dispose.

So inside a provider, `Other.provider.get(ref)` is already correct: the edge
follows this provider's lifetime and disappears with it, nothing extra to
handle. Code that only needs to poke another provider once can pass
`Ref.weakRef()` instead — the provider is not kept alive by it, and there is
nothing to close afterwards.

Never hand a `StrongRef` you constructed yourself to a provider you don't own:
nobody will close it, so the provider stays in `_strongRefs` and is never
disposed. If you must let go of one, `StrongRef.dispose()` is the whole
operation — it flips `isWeakRef` **and** calls `removeDependent` on everything it
holds, so the provider can go back to a weak holder. Owners call exactly the
same `dispose()` — there is no separate close path, and a second call is a
no-op.

## 6. Refresh

Refresh means "re-run the hooks of everything below", not "recreate":

```dart
SettingController.provider.refresh();      // one provider
ref.refresh();                             // every provider this ref reads
ProviderContainerManager.global.refresh(); // whole app
```

`ProviderContainerManager` fans the call out to every registered ref, so a
`ProviderContainer` subtree or a `RouteNode` can be refreshed in isolation.

## 7. Containers and routes

`ProviderContainer` creates a `ProviderContainerManager` for its subtree and
registers it to the global one; `ProviderContainerManager._of(context)` finds it.
A ref picks its manager in `ProviderRef._resolveManager`: container scope →
router's `globalDependence` → global.

Registration itself is `ProviderContainerMixin.attachManager` / `detachManager`
on either side: a `ProviderRef` or a nested manager hands itself to a manager
(`_addContainer`), and leaves again on `dispose()`, which `ProviderRef` and
`ProviderContainerManager` override as `detachManager(); super.dispose();`.

`RouteNode` gives each route its own manager: `init(manager)` attaches it to the
parent, `clear()` and `close()` release the route's refs.

## 8. Gotchas

- Notifiers read inside a provider factory are **not** tracked: the creation zone
  only carries `CircularType`, not `NotifierMixin`. A provider therefore does not
  rebuild when a notifier it read changes (see known issues).
- `AList` / `AMap` mutate first and notify unconditionally — `addAll([])` or a
  no-op `sort()` still triggers rebuilds. That is deliberate: calling a mutator
  is also how an owner forces a refresh from the outside.
- A strong ref you build yourself is yours to close; weak ones are not.
  `ProviderStateMixin`, `NotifyScope.provider`, `RouteNode`,
  `ProviderContainer` and `ProviderBase.ref` are closed by their owners (see
  §5), so a provider calling `other.provider.get(ref)` needs no extra handling.
  `WeakRef.refresh()` asserts: a weak handle keeps no providers to refresh.
- `InstanceCreator.value()` returns `null` while the instance is being created or
  after a failed creation; it never throws `LateInitializationError`.
- `getError` / `value` look the instance up by `(group, key ?? params)`; pass the
  same `key` you used with `get`.
- A `dispose()`d `Ref` is weak from then on and cannot be made strong again.
