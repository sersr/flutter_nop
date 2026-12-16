import 'package:flutter/widgets.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

/// `.value` subscribes to the element that is building: an element build is
/// the only read scope. A node recompute and a provider factory create objects,
/// so they declare their edges with `watchRef(ref)` instead. `read` never
/// subscribes. Nothing here uses a zone, so a plain read outside a build stays a
/// plain read.
void main() {
  testWidgets('`.value` 在 .ns 里自动 watch，read 不订阅', (tester) async {
    final node = 0.val;
    var builds = 0;

    Widget build() => (BuildContext context) {
      builds++;
      return Text('${node.value}');
    }.ns;

    await tester.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: build()),
    );
    expect(find.text('0'), findsOneWidget);
    expect(builds, 1);

    node.value = 1;
    await tester.pump();
    expect(find.text('1'), findsOneWidget);
    expect(builds, 2, reason: '`.value` should have subscribed the element');

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('零参 builder 同样是读取作用域', (tester) async {
    final node = 0.val;
    var builds = 0;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: (() {
          builds++;
          return Text('${node.value}');
        }).ns,
      ),
    );
    expect(find.text('0'), findsOneWidget);

    node.value = 3;
    await tester.pump();
    expect(find.text('3'), findsOneWidget);
    expect(builds, 2);
  });

  testWidgets('ProviderCallback 形状同样自动 watch', (tester) async {
    final node = 0.val;
    var builds = 0;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ((BuildContext context, Ref ref) {
          builds++;
          return Text('${node.value}');
        }).ns,
      ),
    );
    expect(find.text('0'), findsOneWidget);

    node.value = 2;
    await tester.pump();
    expect(find.text('2'), findsOneWidget);
    expect(builds, 2);
  });

  testWidgets('scope 之外读 .value 不订阅', (tester) async {
    final node = 0.val;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Text('${node.value}'),
      ),
    );
    expect(find.text('0'), findsOneWidget);

    node.value = 1;
    await tester.pump();
    expect(find.text('0'), findsOneWidget, reason: 'no scope, no subscription');
  });

  testWidgets('autoHoldEnabled 节点开关与全局开关都能关掉自动订阅', (tester) async {
    final node = 0.val;
    node.autoHoldEnabled = false;
    autoHoldEnabledGlobal = false;
    addTearDown(() {
      node.autoHoldEnabled = true;
      autoHoldEnabledGlobal = true;
    });

    Widget build() => ((BuildContext context) => Text('${node.value}')).ns;

    await tester.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: build()),
    );
    expect(find.text('0'), findsOneWidget);

    node.value = 1;
    await tester.pump();
    expect(find.text('0'), findsOneWidget, reason: 'both switches off');

    autoHoldEnabledGlobal = true;
    node.value = 2;
    await tester.pump();
    expect(find.text('0'), findsOneWidget, reason: 'the node still opted out');

    node.autoHoldEnabled = true;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: build()),
    );
    expect(find.text('2'), findsOneWidget);

    node.value = 3;
    await tester.pump();
    expect(
      find.text('3'),
      findsOneWidget,
      reason: 'both switches on: subscribes',
    );
  });

  testWidgets('派生节点的 builder 不会隐式建边，必须显式声明', (tester) async {
    final a = 1.val;
    final b = 2.val;
    var computes = 0;

    final sum = ((Ref ref) {
      computes++;
      return a.watchRef(ref) + b.watchRef(ref);
    }).val;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ((BuildContext context) => Text('${sum.value}')).ns,
      ),
    );
    expect(find.text('3'), findsOneWidget);
    final initial = computes;

    a.value = 10;
    await tester.pump();
    await tester.pump();
    expect(
      computes,
      greaterThan(initial),
      reason: '`watchRef(ref)` inside the builder should have held `a`',
    );
    expect(find.text('12'), findsOneWidget);
  });

  testWidgets('派生节点的 builder 里裸 .value 不登记边', (tester) async {
    final a = 1.val;
    var computes = 0;

    final echoed = ((Ref ref) {
      computes++;
      return a.value; // 没有 mount:这条边不该存在
    }).val;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ((BuildContext context) => Text('${echoed.value}')).ns,
      ),
    );
    expect(find.text('1'), findsOneWidget);
    final initial = computes;

    a.value = 7;
    await tester.pump();
    await tester.pump();
    expect(
      computes,
      initial,
      reason: 'a bare `.value` inside a builder must not subscribe the node',
    );

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('provider 工厂必须用 mount 声明依赖', (tester) async {
    final source = 0.val;
    var created = 0;

    final creator = InstanceCreator<int>((ref) {
      created++;
      return source.watchRef(ref);
    });

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ((BuildContext context) => Text('${creator.watch(context)}')).ns,
      ),
    );
    expect(find.text('0'), findsOneWidget);
    expect(created, 1);

    source.value = 5;
    await tester.pump();
    await tester.pump();
    expect(created, 2, reason: 'the held edge should rebuild the provider');
    expect(find.text('5'), findsOneWidget);

    // Let the weak-holder grace window expire so no timer outlives the test.
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('provider 工厂里裸 .value 不会建边', (tester) async {
    final source = 0.val;
    var created = 0;

    final creator = InstanceCreator<int>((ref) {
      created++;
      return source.value; // 没有 mount:provider 不依赖 source
    });

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ((BuildContext context) => Text('${creator.watch(context)}')).ns,
      ),
    );
    expect(find.text('0'), findsOneWidget);
    expect(created, 1);

    source.value = 5;
    await tester.pump();
    expect(
      created,
      1,
      reason: 'a bare `.value` in a factory must not subscribe the provider',
    );

    // Let the weak-holder grace window expire so no timer outlives the test.
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('provider 槽位的 .value 在元素里自动订阅', (tester) async {
    final source = 0.val;
    final creator = InstanceCreator<int>((ref) => source.watchRef(ref));
    // Warm the slot through a strong ref so `.value` has an instance to hand
    // back; the read itself must not subscribe the element.
    final keeper = Ref();
    expect(creator.watchRef(keeper), 0);

    var builds = 0;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ((BuildContext context) {
          builds++;
          return Text('${creator.value()}');
        }).ns,
      ),
    );
    expect(find.text('0'), findsOneWidget);
    expect(builds, 1);

    source.value = 3;
    await tester.pump();
    await tester.pump();
    expect(find.text('3'), findsOneWidget);
    expect(
      builds,
      2,
      reason: '`.value` on the slot should subscribe the element',
    );

    // Let the weak-holder grace window expire so no timer outlives the test.
    await tester.pumpWidget(const SizedBox());
    keeper.dispose();
    await tester.pump(const Duration(seconds: 6));
  });
}
