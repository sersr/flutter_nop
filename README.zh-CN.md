# flutter_nop

面向 Flutter 的响应式状态、作用域 Provider 与页面队列路由。

- **节点（Node）** 持有状态，并通知读取它的 owner。
- **`watch`** 显式地把读取方（widget element、ref、provider）连接到节点或 provider。
- **Provider** 是惰性创建的对象，按声明的依赖重建，并在最后一个 owner 离开时销毁。
- **Router** 用队列维护页面栈，并通过 `MaterialApp.router` 渲染。

完整指南：

- [doc/change_notifier.md](./doc/change_notifier.md) — 状态、provider、`watch`、生命周期
- [doc/router.md](./doc/router.md) — 路由、导航、状态恢复、Web 历史
- [router_demo](https://github.com/sersr/router_demo) — 示例应用

## 安装

```yaml
dependencies:
  flutter_nop: ^4.0.0
```

```dart
import 'package:flutter_nop/flutter_nop.dart'; // 状态 + provider
import 'package:flutter_nop/router.dart';      // 路由
```

## 快速开始

### 1. 用节点和 `.ns` 写一个计数器

```dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nop/flutter_nop.dart';

final count = 0.val; // AV<int> (ValueNotifierRef<int>)

void main() => runApp(const MaterialApp(home: CounterPage()));

class CounterPage extends StatelessWidget {
  const CounterPage({super.key});

  @override
  Widget build(BuildContext context) {
    // `.ns` 会创建一个持有 Ref 的 element。构建函数执行期间，直接读取
    // `.value` 会订阅这个 element，所以 `count.value++` 会触发它重建。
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

任意值都可以创建节点：

```dart
final name = 'Ada'.val;                 // AV<String>
final optional = 'x'.valN;              // AV<String?>
final loading = false.val;              // AV<bool>
final items = <String>[].val.aList;     // AList<String>
final scores = <String, int>{}.val.aMap; // AMap<String, int>
```

`AList` / `AMap` 是基于 `ValueNotifierRef` 的扩展类型：修改它们（例如
`items.add(...)`、`scores['a'] = 1`）只会通知一次。

### 2. 派生状态

当 `NotifierRef` 读取的节点发生变化时，它会重新计算。给它一个接收自身
`Ref` 的 builder 即可；在 builder 内读取 `.value` 已经作用于这个节点，
也可以用 `watch(ref)` 显式声明依赖边：

```dart
final first = 'Ada'.val;
final last = 'Lovelace'.val;

late final fullName = ((Ref ref) {
  return '${first.watch(ref)} ${last.watch(ref)}';
}).val; // NotifierRef<String>
```

在 widget 中用 `fullName.watch(context)` 读取，或在 `.ns` 内用 `.value` 读取。
多个源同时变化时，派生节点每个 microtask 只重算一次。异步 builder 可以对
`Future<T> Function(Ref)` 使用 `.val`，并通过 `valueAsync` 读取。

### 3. Provider

Provider 是由 `InstanceCreator` 缓存、惰性创建的对象。它的工厂函数会收到
provider 自己的 `Ref`；需要 **重建该 provider** 的依赖要在工厂里用
`watch(ref)` 声明：

```dart
final items = <String>[].val.aList;
final discount = false.val;

final class CartSummary extends ProviderBase {
  CartSummary(this.count, this.discount);

  final int count;
  final bool discount;

  static final provider = InstanceCreator(
    (ref) => CartSummary(
      items.watch(ref).length, // 重建边：items -> CartSummary
      discount.watch(ref),     // 重建边：discount -> CartSummary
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

当 widget 自己没有 ref 时，`CartSummary.provider.watch(context)` 是更短的写法：
它直接挂载该 element，并在 provider 变化时触发 element 重建：

```dart
Widget cartSummary(BuildContext context) {
  final summary = CartSummary.provider.watch(context);
  return Text('${summary.count} items');
}
```

provider 在第一次 `watch` 时创建，只要还有至少一个 owner 在 watch 它就保持存活；
最后一个 owner 离开后，它会在当前事件轮次结束时销毁（调用 `onDispose`）。
不需要容器，也不需要记得手动调用 `dispose()`。

### 4. 路由

`NRouter` 实现了 `RouterConfig<RouteQueue>`，可以直接接入
`MaterialApp.router`：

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

// 跳转并等待页面返回结果
final entry = router.go('/detail/42', extra: {'tab': 'info'});
final result = await entry.popped;
```

路由通过 `NPageMain` / `NPage` 树声明，可以手写，也可以用 `nop_gen` 从
`@RouterMain` / `@RouterPage` 生成。关于路由树、导航、重定向、错误页、
状态恢复、Web 历史和自定义页面，见 [doc/router.md](./doc/router.md)。

## `watch`：完整规则

读取状态有两种形式：

- **节点上的 `value`**：只在读取作用域内才会订阅。唯一的作用域是由 `.ns`
  （或派生节点/provider 的 builder）压入的 element 构建过程。在其他任何地方
  （普通的 `State.build`、事件回调、测试中），`.value` 只是普通读取，不会订阅。
- **`watch(owner)`**：所有地方都可以使用的显式形式。`watch` 返回的是
  **值**（节点）或**实例**（provider），而不是句柄。`owner` 指定读取方：
  - `BuildContext` 会挂载对应的 element（`watch(context)`）；
  - `Ref` 会挂载这个 ref 本身（`watch(ref)`）；
  - 在 `ProviderBase` 内部，`this` 就是 owner：`watch(this)` 会在实例生命周期内
    持有方法里读取到的内容。

| 读取发生的位置 | 写法 | 什么会变化 |
| --- | --- | --- |
| `.ns` builder 内（`() => ... .ns`、`(context) => ... .ns`、`(context, ref) => ... .ns`） | `node.value`、`provider.watch(context)` | `.ns` 对应的 element 重建 |
| 普通 `StatelessWidget` / `State.build` | `node.watch(context)`、`provider.watch(context)` | 该 element 重建（加不加 `.ns` 都可以） |
| `.ns` builder 内同时需要 `Ref` 给 provider 用 | `(context, ref) => ... provider.watch(ref)` | `.ns` 对应的 element 重建 |
| provider 工厂（`InstanceCreator` / `InstanceCreatorParams`） | `other.watch(ref)`、`node.watch(ref)` | 源变化时重建 provider |
| 派生节点 builder（`NotifierRef` / `NotifierRefAsync`） | `node.value` 或 `node.watch(ref)` | 派生节点重新计算 |
| `ProviderBase` 方法中需要 **持有** provider | `other.watch(this)` | 边在实例生命周期内存在；实例本身 **不会** 重建 |
| `ProviderBase` 方法中需要 **响应变化** | 自己的 `Ref(onChanged: ...)`，在 `onDispose()` 中释放 | 变化时回调；不触发重建 |
| 事件回调 / 一次性读取，不需要边 | `creator.read()` | 按需创建，不订阅 |
| 查看已经创建好的 provider | `creator.value()` | 未创建时返回 `null`；绝不触发创建 |

关键结论：

- `creator.watch(context)` 返回 provider 实例，例如 `CartSummary`，而不是
  `Ref`。字段和方法直接从实例上读。
- `Ref` 是有身份的 owner：通过同一个 ref 两次读取同一个 provider 只算 **一条**
  边。释放 ref 会移除它的所有边，已释放的 ref 不能再次使用。
- owner 是弱持有；provider 不会把读取方钉住。没有容器时，让 provider 存活的是
  已挂载的 element 或被持有的 ref。
- 页面级生命周期用 `ProviderContainer` 接管：`watch(context)` 会把 provider 槽位
  登记到最近的容器管理器，多个容器共享时计数，最后一个容器卸载才释放；容器内部
  通过 `watch(this)` 建立的依赖不单独计数，随对象一起释放。在 element build
  作用域内调用 `read()` 也会登记容器，但它仍然不订阅 element；拿不到管理器时按
  grace 倒计时释放。
- **没有 `ProviderContainer` 时，被 watch 的对象不能自己强引用它的 reader，否则
  永远不会释放。** 比如产物内部保存一个挂在自己槽位上的 `Ref`（或保存了持有该
  ref 的对象），就会形成 `creator 缓存 → 槽位 → 产物 → Ref → 槽位` 的强引用环：
  槽位里的弱边指向的 ref 被产物一直保活，`hasDependents` 永远不为空，槽位、产物
  和 `onDispose` 都不会释放，GC 也打不破这个环。接入 `ProviderContainer` 后释放
  由容器驱动，这个环不会再钉住槽位；仍建议 ref 由外部 owner 持有，不用时
  `dispose()`。
- `.ns` 只作用于它的 builder 函数体。在 builder 运行之前、外层 `build` 中的
  `.value` 读取只是普通读取。

## 错误示例与正确写法

### 1. 普通 `build` 里的 `.value` 不会订阅

```dart
// 错误：build 不是读取作用域；count 变化不会重建这个 widget。
class CounterText extends StatelessWidget {
  const CounterText({super.key});

  @override
  Widget build(BuildContext context) {
    return Text('${count.value}');
  }
}
```

```dart
// 正确（a）：包一层 builder，让 `.value` 订阅这个 element。
class CounterText extends StatelessWidget {
  const CounterText({super.key});

  @override
  Widget build(BuildContext context) {
    return (() => Text('${count.value}')).ns;
  }
}
```

```dart
// 正确（b）：用 watch(context) 显式指定这个 element。
class CounterText extends StatelessWidget {
  const CounterText({super.key});

  @override
  Widget build(BuildContext context) {
    return Text('${count.watch(context)}');
  }
}
```

### 2. 在外层 `build` 中读取，位于 `.ns` 之外

```dart
// 错误：字符串在 .ns 压入 ref 之前就已经求值，因此没有订阅。
Widget build(BuildContext context) {
  final label = '${count.value}';
  return (() => Text(label)).ns;
}
```

```dart
// 正确：在 builder 内部读取，或者在外部使用 watch(context)。
Widget build(BuildContext context) {
  return (() => Text('${count.value}')).ns;
}

Widget build2(BuildContext context) {
  final label = '${count.watch(context)}';
  return Text(label);
}
```

### 3. provider 工厂必须用 `watch(ref)` 声明依赖，`.value` 不记录边

```dart
// 错误：工厂里的 `.value` 只是普通读取；items 变化时 CartSummary 永远
// 不会重建。
final summary = InstanceCreator(
  (ref) => CartSummary(items.value.length),
);
```

```dart
// 正确：watch(ref) 为这个 provider 记录重建边。
final summary = InstanceCreator(
  (ref) => CartSummary(items.watch(ref).length),
);
```

### 4. 依赖应该写在工厂里，而不是 `ProviderBase` 构造函数里

```dart
// 错误：构造函数体不是建立 provider 依赖边的地方；实例会永远保留第一次的值。
final class CartSummary extends ProviderBase {
  CartSummary() {
    count = items.value.length;
  }
  late final int count;

  static final provider = InstanceCreator((ref) => CartSummary());
}
```

```dart
// 正确：由工厂计算依赖，并通过构造函数参数传入。
final class CartSummary extends ProviderBase {
  CartSummary(this.count);
  final int count;

  static final provider = InstanceCreator(
    (ref) => CartSummary(items.watch(ref).length),
  );
}
```

在 `ProviderBase` 方法中，`watch(this)` 不会重建实例，只会在实例生命周期内
**持有** 它读取的内容：

```dart
final class SyncService extends ProviderBase {
  SyncService() {
    _changes = Ref(onChanged: _onTokenChanged);
  }

  late final Ref _changes;

  void start() {
    // 只要 SyncService 活着就持有 auth；SyncService 本身不会重建。
    auth.watch(this);
    // 响应 token 变化，但不重建 SyncService。
    token.watch(_changes);
  }

  void _onTokenChanged() => debugPrint('token changed');

  @override
  void onDispose() => _changes.dispose();
}
```

### 5. `read()` 和 `value()` 不会订阅

```dart
// 错误：read() 会创建 provider，但不记录边，所以 summary 变化时这个 widget
// 永远不会重建。
Widget build(BuildContext context) {
  final summary = CartSummary.provider.read();
  return Text('${summary.count}');
}
```

```dart
// 错误：value() 只是查看；在还没有任何东西创建它之前会返回 null。
Widget build(BuildContext context) {
  final summary = CartSummary.provider.value();
  return Text('${summary?.count}');
}
```

```dart
// 正确：watch(context) 在第一次使用时创建，并订阅当前 element。
Widget build(BuildContext context) {
  final summary = CartSummary.provider.watch(context);
  return Text('${summary.count}');
}
```

在事件回调或不需要重建的一次性逻辑中使用 `read()`；只有在查看可能已经存在的
实例时才使用 `value()`。

### 6. 不要在 `build` 中创建 `Ref()`，也不要忘记释放长期持有的 ref

```dart
// 错误：每次 build 都新建 Ref；旧 ref 保留着边，而且永远不会被释放。
Widget build(BuildContext context) {
  final ref = Ref();
  return Text('${count.watch(ref)}');
}
```

```dart
// 正确：使用 watch(context)，或者让 `.ns` 管理 ref。
Widget build(BuildContext context) {
  return ((context, ref) => Text('${count.watch(ref)}')).ns;
}
```

```dart
// 错误：保存在 State 中的 ref 在 State 销毁后仍然保留 provider 边。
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
// 正确：自己创建的 Ref 要自己释放。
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

由 `.ns` 管理的 ref 由对应 element 创建和释放，不要自己释放它。

### 7. 不要传入临时的 owner，也不要 watch 临时创建的节点

```dart
// 错误：`count.watch(owner)` 中的 `owner` 是读取方，不是被 watch 的值。
// 临时创建的 Object 没有外部引用，也没有重建语义：它被弱持有，通知不到
// 任何人，而且随时会被回收。
count.watch(Object());

// 错误：被 watch 的节点本身是内联创建的，没有任何地方持有它。每次 build
// 都会创建一个带全新状态的新节点，它上面的变化不会传给任何人。
Widget build(BuildContext context) => Text('${(0.val).watch(context)}');
```

```dart
// 正确：在 build 之外保留节点，并使用有意义的 owner。
final count = 0.val;

void initState() {
  super.initState();
  count.watch(context); // 或者持有一个 Ref / ChangeNotifier 并用它来 watch
}
```

```dart
// 正确：使用 element（context）、Ref、已挂载的节点或 ChangeNotifier
// 作为 owner，并在需要这条边的时间内保持 owner 存活。
final ref = Ref(onChanged: () => debugPrint('changed'));
count.watch(ref);
// ...
ref.dispose();
```

### 8. 不要在 `build` 中创建派生节点

```dart
// 错误：每次 build 都新建 NotifierRef —— 它永远不会被释放，依赖边也会被
// 反复重建。
Widget build(BuildContext context) {
  final total = ((Ref ref) => price.watch(ref) * qty.watch(ref)).val;
  return Text('${total.watch(context)}');
}
```

```dart
// 正确：派生节点只声明一次；只有当它被某个生命周期会结束的对象持有时
// 才需要释放它。
late final total = ((Ref ref) => price.watch(ref) * qty.watch(ref)).val;

Widget build(BuildContext context) {
  return Text('${total.watch(context)}');
}
```

### 9. owner 生命周期：`watch(context)` 与 `read()`

```dart
// 错误：页面需要持续更新，却使用了一次性读取。
final summary = CartSummary.provider.read();
```

```dart
// 正确：展示变化数据的 widget 应该 watch 它。
final summary = CartSummary.provider.watch(context);
```

除非有东西持续 watch，否则 provider 并不是全局单例。页面级 provider 的生命周期
和 watch 它的 element 一样长；如果状态需要比 widget 活得更久，就让它被生命周期
更长的 owner 持续 watch（例如被多个路由读取的节点，或应用级 element）。需要由
页面统一接管实例释放时，在页面顶部包一层 `ProviderContainer`，其中的
`watch(context)` 会登记到容器；多个容器共享同一实例时等最后一个容器卸载再释放。
每个 `.ns` element 也自带 `ContainerManager`，在其 builder 或子树里通过
context watch 的 provider 会挂到该 manager 上，`.ns` 卸载时一并释放。

### 10. 不要让被 watch 的对象强引用自己的 reader（旧路径限制）

```dart
// 没有 ProviderContainer 时的危险写法：产物自己保存了挂在自己槽位上的 Ref。
// creator 缓存 → 槽位 → 产物 → Ref → 槽位 形成强引用环：
// 槽位永远有依赖，产物和 onDispose 永远不会被释放，GC 也回收不了。
final class Node extends ProviderBase {
  ...
}
```

```dart
// 正确：Ref 由外部 owner 持有，在不再需要时 dispose()；
// 页面级的 provider 则放进 ProviderContainer，由容器计数决定释放时机。
final ref = Ref();
provider.watch(ref);
// ...
ref.dispose();
```

槽位只在依赖归零时关闭，而依赖表本身是弱引用；一旦被 watch 的产物强持有挂在
自己槽位上的那个 `Ref`，弱边指向的对象就变成了永远可达，槽位再也不会关闭。
接入 `ProviderContainer` 后释放由容器管理器驱动，这个环不会再卡住槽位，但
ref 的寿命仍应由外部 owner 决定，不要把它藏进被 watch 的对象里。

## Provider 细节

```dart
final user = InstanceCreatorParams<UserController, String>(
  (ref) => UserController(ref.params),
);

user.watch(context, '42');                    // 变化时重建，缓存 key 为 ('42')
user.watch(ref, '42', group: 'editor');       // 独立的缓存条目
user.watch(context, '42', key: 'shared');     // `key` 覆盖 key 中的 `params`
user.read('42');                              // 一次性读取，不建立边
user.value('42');                             // 查看，未创建时返回 null
user.refresh('42');                           // 重建当前存活实例一次
InstanceManager.refresh();                    // 重建所有存活实例
```

- `InstanceCreator.withoutRef(() => Obj())`（以及带 `Params` 的变体）用于声明
  不依赖任何东西的工厂。
- `ProviderBase` 钩子：`onInit`、`onRefresh`、`onDispose`、`mounted`、`isClosed`；
  把 `this` 传给 `watch`，可以获得与实例同生命周期的边。
- 调用 `creator.value()` / `creator.read()` 时，要传入与 watch 时相同的
  `group` / `key` / `params`。
- 失败的工厂不会被缓存；下一次读取会重试。
- `creator.refresh()` 会重新执行工厂，并在结果变化时通知 watcher。产物是存活
  节点的 creator 不会被重建；应该刷新节点本身。

## 路由细节

手写页面树：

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

导航：

```dart
final entry = router.go('/detail/42');           // 按 location 跳转
final entry2 = router.goPage(detailPage, params: {'id': '42'});
final result = await entry.popped;               // pop() 返回的结果

router.goReplacement('/settings', result: 'replaced'); // 替换栈顶条目
router.pop('done');                              // 完成栈顶条目的 popped
router.maybePop();
router.popUntil((entry, route) => entry?.path == '/home');
```

使用 `nop_gen` 生成路由：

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

// 每次调用都返回一个只能使用一次的 RouterAction
final entry = NavRoutes.detail(id: '42').go();
```

完整 API、结果、重定向、错误页、状态恢复、Web `updateLocation`、自定义页面和
注意事项见 [doc/router.md](./doc/router.md)。

## 测试与示例

- [doc/change_notifier.md](./doc/change_notifier.md) — 完整的状态 / provider 指南
- [doc/router.md](./doc/router.md) — 完整的路由指南
- [router_demo](https://github.com/sersr/router_demo) — 可运行的示例应用