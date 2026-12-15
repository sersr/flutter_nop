# state manager & route generator

example: [router_demo](https://github.com/sersr/router_demo)

## state manager

Nodes hold a value and record the **owners** that read them; providers are
lazily created objects cached by their creator. An owner — an element, a state, a
node — is held weakly and keyed by identity, so one owner is one edge, a reader
never pins a provider, and a provider closes at the end of the turn in which its
last owner left. The full guide is
[doc/change_notifier.md](./doc/change_notifier.md).

```dart
import 'package:flutter_nop/flutter_nop.dart';

final count = 0.val;                       // ValueNotifierRef<int>

Widget counter(BuildContext context) {
  // inside `.ns` a plain `.value` read subscribes this element
  return (() => Text('${count.value}')).ns;
}
```

A provider declares what it is rebuilt by in its factory, through
`watch(ref)` (another provider) or `watch(ref)` (a notifier).
A factory creates objects and runs their constructors, so a bare `.value` read
there is a plain read: it records nothing on the provider's behalf.

```dart
final class Counter extends ProviderBase {
  Counter(this.value);
  final int value;
  static final provider = InstanceCreator(
    (ref) => Counter(count.watch(ref)),     // recreate edge: count -> Counter
  );
}

Widget counterText(BuildContext context) {
  return (context, ref) {
    final counter = Counter.provider.watch(ref).value;
    return Text('${counter.value}');
  }.ns;
}
```

`Counter.provider.watch(context)` is the shorter form when the widget has no ref
of its own — it mounts the element itself, no ticket object in between. Inside a `ProviderBase` instance every edge is explicit too — use
`selfRef` (`count.watch(selfRef)`), or `provider.read()` when no edge is wanted.

## route generator

pubspec.yaml:

```yaml
  dependencies:
    nop:

  dev_dependencies:
    nop_gen:
    build_runner:
```

Routes are declared with `RouterMain` / `RouterPage` from `package:nop`:

```dart
// routes.dart

    import 'package:nop/nop.dart';

    part 'routes.g.dart';

    @RouterMain(
      page: MyHomePage,
      pages: [
        RouterPage(page: SecondPage),
      ],
    )
    class AppRoutes {}

    class SecondPage extends StatelessWidget {
        const SecondPage({super.key});
        //...
    }
```

    dart run build_runner build --delete-conflicting-outputs

The generated file holds one `NPage` per route (`NPageMain` for the root, its
`pageBuilder` returning a `MaterialIgnorePage`), plus a `NavRoutes` class whose
static methods return a `RouterAction`. `className` / `navClassName` on
`RouterMain` rename those two classes.

### router

`NRouter` implements `RouterConfig`, so it plugs into `MaterialApp.router`
directly. The import is `package:flutter_nop/router.dart`:

```dart
import 'package:flutter_nop/router.dart';

final router = NRouter(rootPage: ...);   // the generated NPageMain

final app = MaterialApp.router(routerConfig: router);
```

`router.build(context)` is the alternative, for `MaterialApp.builder`.

example: [router_demo](https://github.com/sersr/router_demo/tree/main/lib/_routes/route.dart)
