# flutter_nop_example

Runnable demo of `flutter_nop` combining the queue-based `NRouter` with
`change_notifier` state and page-scoped providers.

## Run

```bash
cd example
flutter run -d macos   # or: flutter run -d chrome
```

## What it shows

- `NRouter` with `nop_gen`: routes declared via `@RouterMain` / `RouterPage`
  (`@Param()` path params, `@Param.query()` query params), generated `Routes` /
  `NavRoutes` actions, `goReplacement`, `pop(result)`, `popUntil`,
  `RouterPage(requiredGroupId: true)` / `groupId`, redirects, error routes, `popped` results, `RouteQueue` stack, and
  `RouteQueueEntryStateMixin`.
- `change_notifier`: `ValueNotifierRef` global state (`darkMode`), `AList` log
  store, derived `NotifierRef` (`logCount`), `.ns` / `watch(context)`.
- Page-scoped providers: `PageInstanceCreator`, `.shared` with `autoGroup`,
  `PageInstanceCreatorParams`, `watchProvider(this)`, `readPage`, lifecycle
  logging in `onInit` / `onDispose`.
- Log panel: fixed above every page, collapsible to a small pill, expandable
  again with clear button.