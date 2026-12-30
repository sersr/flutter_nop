# flutter_nop

面向 Flutter 的响应式状态、作用域 Provider 与页面队列路由。

- **节点（Node）** 持有状态，并通知读取它的 owner。
- **`watch`** 显式地把读取方（widget element、ref、provider）连接到节点或 provider。
- **Provider** 是惰性创建的对象，按声明的依赖重建，并在最后一个 owner 离开时销毁。
- **Router** 用队列维护页面栈，并通过 `MaterialApp.router` 渲染。

完整指南：

- [doc/change_notifier.md](./doc/change_notifier.md) — 状态、provider、`watch`、生命周期
- [doc/router.md](./doc/router.md) — 路由、导航、状态恢复、Web 历史
- [example](./example/README.md) — 可运行的 NRouter + change_notifier 示例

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
final tags = <String>{}.val.aSet;        // ASet<String>
```

`AList` / `AMap` / `ASet` 是基于 `ValueNotifierRef` 的扩展类型：修改它们（例如
`items.add(...)`、`scores['a'] = 1`、`tags.add('x')`）只会通知一次。

### 2. 派生状态

当 `NotifierRef` 读取的节点发生变化时，它会重新计算。给它一个接收自身
`Ref` 的 builder 即可；在 builder 内读取 `.value` 已经作用于这个节点，
也可以用 `watchRef(ref)` 显式声明依赖边：

```dart
final first = 'Ada'.val;
final last = 'Lovelace'.val;

late final fullName = ((Ref ref) {
  return '${first.watchRef(ref)} ${last.watchRef(ref)}';
}).val; // NotifierRef<String>
```

在 widget 中用 `fullName.watch(context)` 读取，或在 `.ns` 内用 `.value` 读取。
多个源同时变化时，派生节点每个 microtask 只重算一次。异步 builder 可以对
`Future<T> Function(Ref)` 使用 `.val`，并通过 `valueAsync` 读取。

### 3. Provider

Provider 是由 `PageInstanceCreator` 在 `PageScope` 中缓存、惰性创建的对象。
`PageScope` 持有实例、调用 `ProviderBase` 生命周期并在页面作用域释放时销毁它：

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

`ProviderContainer`（路由页面会自动包一层）为子树提供最近的 `PageScope`。
跨页面共享实例使用 `PageInstanceCreator.shared(...)`：每个读取它的页面作用域
持有一个租约，最后一个页面退出时释放。`ProviderBase` 方法内可以用
`Other.provider.watchProvider(this)` 在当前实例所属的 `PageScope` 中读取依赖。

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

- **节点的 `value`**：只在读取作用域内订阅。唯一的读取作用域是 `.ns`（或派生节点
  builder）在构建期间压入的元素作用域；普通 `State.build`、事件回调、测试中的
  `.value` 只是普通读取。
- **`watch`**：所有地方都可以使用的显式形式，返回**值**（节点）或**实例**
  （provider），不是句柄。读取方由方法名指定：
  - `node.watch(context)` 挂载该 element；
  - `node.watchRef(ref)` 挂载 ref 本身；
  - `Other.provider.watchProvider(this)` 在 ProviderBase 所属页面作用域读取；
  - `creator.watch(context)` / `creator.read(scope)` 从页面作用域读取 provider。

| 读取发生的位置 | 写法 | 什么会变化 |
| --- | --- | --- |
| `.ns` builder 内 | `node.value`、`node.watch(context)` | `.ns` 对应的 element 重建 |
| 普通 `StatelessWidget` / `State.build` | `node.watch(context)` | 该 element 重建 |
| `.ns` builder 内同时需要 `Ref` | `node.watchRef(ref)` | `.ns` 对应的 element 重建 |
| 派生节点 builder（`NotifierRef` / `NotifierRefAsync`） | `node.watchRef(ref)` | 派生节点重新计算 |
| `ProviderBase` 方法内 | `Other.provider.watchProvider(this)` | 在 owner 的 `PageScope` 中读取/创建 |
| 事件回调 / 一次性读取 | `creator.read(scope)` | 按需创建，不订阅 |
| 查看已经创建好的 provider | `creator.value(scope)` | 未创建时返回 `null`；绝不触发创建 |

关键结论：

- `creator.watch(context)` 返回 provider 实例，而不是 `Ref`。
- `Ref` 是有身份的 owner：通过同一个 ref 两次读取同一个节点只算 **一条**边。
  释放 ref 会移除所有边，已释放的 ref 不能再次使用。
- 通知依赖表是弱引用；provider 生命周期由外层 `PageScope` 管理，而不是 watch 边。
- `.ns` 只作用于 builder 函数体；在它之前的外层 `build` 中读取 `.value` 不订阅。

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

### 3. Provider 必须处于 `PageScope` 之下

```dart
// 错误：context 上方没有 PageScope。
Widget build(BuildContext context) {
  final summary = CartSummary.provider.watch(context);
  return Text('${summary.count}');
}
```

```dart
// 正确：在页面/子树外包 ProviderContainer，或使用路由页面
// （路由会自动包 ProviderContainer）。
ProviderContainer(
  child: Builder(
    builder: (context) {
      final summary = CartSummary.provider.watch(context);
      return Text('${summary.count}');
    },
  ),
)
```

### 4. `ProviderBase` 内使用 `watchProvider(this)`

```dart
final class SyncService extends ProviderBase {
  SyncService() {
    _changes = Ref(onChanged: _onTokenChanged);
  }

  late final Ref _changes;

  void start() {
    // 在该实例所属的 PageScope 中读取另一个 provider。
    final auth = AuthService.provider.watchProvider(this);
    auth.token.watch(_changes);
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
  return Text('${count.watchRef(ref)}');
}
```

```dart
// 正确：使用 watch(context)，或者让 `.ns` 管理 ref。
Widget build(BuildContext context) {
  return ((context, ref) => Text('${count.watchRef(ref)}')).ns;
}
```

```dart
// 错误：保存在 State 中的 ref 在 State 销毁后仍然保留 provider 边。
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
// 正确：自己创建的 Ref 要自己释放。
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

由 `.ns` 管理的 ref 由对应 element 创建和释放，不要自己释放它。

### 7. 在 `build` 之外保留被 watch 的节点

```dart
// 错误：被 watch 的节点本身是内联创建的，没有任何地方持有它。每次 build
// 都会创建一个带全新状态的新节点，它上面的变化不会传给任何人。
Widget build(BuildContext context) => Text('${(0.val).watch(context)}');
```

```dart
// 正确：在 build 之外保留节点，并通过 context 或 ref 读取它。
final count = 0.val;

void initState() {
  super.initState();
  count.watch(context); // 或者持有 Ref / ChangeNotifier，使用 watchRef/watchNotifier
}
```

```dart
// 正确：element（context）、Ref、已挂载节点或 ChangeNotifier 都可以作为读取方，
// 并在需要这条边的时间内保持存活。
final ref = Ref(onChanged: () => debugPrint('changed'));
count.watchRef(ref);
// ...
ref.dispose();
```

### 8. 不要在 `build` 中创建派生节点

```dart
// 错误：每次 build 都新建 NotifierRef —— 它永远不会被释放，依赖边也会被
// 反复重建。
Widget build(BuildContext context) {
  final total = ((Ref ref) => price.watchRef(ref) * qty.watchRef(ref)).val;
  return Text('${total.watch(context)}');
}
```

```dart
// 正确：派生节点只声明一次；只有当它被某个生命周期会结束的对象持有时
// 才需要释放它。
late final total = ((Ref ref) => price.watchRef(ref) * qty.watchRef(ref)).val;

Widget build(BuildContext context) {
  return Text('${total.watch(context)}');
}
```

### 9. PageScope 管理 provider 生命周期

```dart
// 错误：widget 需要更新，却做了一次性读取。
final summary = CartSummary.provider.read(scope);
```

```dart
// 正确：页面作用域下的 widget 使用 watch(context)。
final summary = CartSummary.provider.watch(context);
```

页面级实例随其 `PageScope` 存在，直到作用域释放才调用 `onDispose()`。需要跨页面
共享时使用 `PageInstanceCreator.shared(...)`：每个读取它的页面作用域持有租约，
最后一个释放时销毁共享实例。

### 10. Ref 的生命周期

自己创建的 `Ref` 由自己 `dispose()`；`.ns` 创建的 ref 由 element 释放。释放 ref
会移除它持有的边。长期存在的 ref 应由外部对象持有，并在对象销毁时释放。

## Provider 细节

```dart
final user = PageInstanceCreatorParams<UserController, String>(
  (params) => UserController(params),
);

user.watch(context, '42');                      // (路由 group, '42')
user.watch(context, '42', group: 'editor');    // (editor, '42')
user.watch(context, '42', autoGroup: false);    // (null, '42')
user.read(scope, '42');                         // 一次性读取，不建立边
user.value(scope, '42');                        // 查看，未创建时返回 null
```

- `PageInstanceCreator` 的工厂不接收 `Ref`；`PageInstanceCreatorParams` 的工厂
  接收 `params`。
- `PageInstanceCreator.shared` / `PageInstanceCreatorParams.shared` 通过租约计数
  跨页面作用域共享同一个实例。
- `ProviderBase` 钩子：`onInit`、`onDispose`、`mounted`、`isClosed`；
  `mounted` 在所属作用域存活期间为 true。
- 带 `BuildContext` 的读取（`watch`、`readPage`）默认 `autoGroup: true`，
  自动从 `RouteQueueEntry.getGroup(context)` 获取 `group`；显式传入 `group`
  时以显式值为准，`autoGroup: false` 则保持 `null`。
- `watchProvider` 遵循同样的 `autoGroup` 规则，从 owner 的 `PageScope.groupId`
  获取。
- 调用 `creator.value(scope, ...)` / `creator.read(scope, ...)` 时，要传入与
  watch 时相同的 `group` / `params`。
- 失败的工厂不会被缓存；下一次读取会重试。
- `MultiNotifierRef` 按 key 创建 `NotifierRef` 多实例。

## 路由细节

手写页面树：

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

// 每次调用都返回一个只能使用一次的 RouterAction
final entry = NavRoutes.detail(id: '42', groupId: NPage.newGroupKey).go();
// 移除条目直到 (entry) => true，再推入新页面
NavRoutes.homePage().pushAndRemoveUntil((entry) => entry.nPage.fullPath == '/');
// 移除全部条目，使新页面成为栈底首页
NavRoutes.homePage().goRemoveAll();
```

完整 API、结果、重定向、错误页、状态恢复、Web `updateLocation`、自定义页面和
注意事项见 [doc/router.md](./doc/router.md)。

## 测试与示例

- [doc/change_notifier.md](./doc/change_notifier.md) — 完整的状态 / provider 指南
- [doc/router.md](./doc/router.md) — 完整的路由指南
- [example](./example/README.md) — 可运行的 NRouter + change_notifier 示例