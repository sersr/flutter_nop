import 'package:flutter_nop/router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ProbePage extends StatefulWidget {
  const _ProbePage({required this.label, this.onInit});

  final String label;
  final void Function(BuildContext context)? onInit;

  @override
  State<_ProbePage> createState() => _ProbePageState();
}

class _ProbePageState extends State<_ProbePage> {
  @override
  void initState() {
    super.initState();
    widget.onInit?.call(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(body: Center(child: Text(widget.label)));
  }
}

class _DialogHandle {
  late final Future<void> future;
  bool closed = false;
}

RouteQueueEntryPage _builder(RouteQueueEntry entry) {
  return NRouterPage(
    key: entry.pageKey,
    entry: entry,
    child: _ProbePage(label: entry.nPage.fullPath),
  );
}

class _Harness {
  _Harness({void Function(BuildContext context)? onAInit}) {
    router = NRouter(
      rootPage: NPageMain(
        path: '/',
        pageBuilder: _builder,
        pages: [
          NPage(
            path: 'a',
            pageBuilder: (entry) {
              return NRouterPage(
                key: entry.pageKey,
                entry: entry,
                child: _ProbePage(label: '/a', onInit: onAInit),
              );
            },
          ),
          NPage(path: 'b', pageBuilder: _builder),
          NPage(path: 'c', pageBuilder: _builder),
        ],
      ),
    );
  }

  late final NRouter router;

  RouterAction action(String path) {
    final page = router.rootPage.getPageFromLocation(path)!;
    return RouterAction(page, router);
  }
}

void main() {
  testWidgets('pushAndRemoveUntil((_) => false) removes every page', (
    tester,
  ) async {
    final harness = _Harness();
    final router = harness.router;

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();
    expect(find.text('/'), findsOneWidget);

    final a = router.go('/a');
    await tester.pumpAndSettle();
    final b = router.go('/b');
    await tester.pumpAndSettle();
    expect(router.routeQueue.length, 3);

    final c = harness.action('/c').pushAndRemoveUntil((_) => false);

    expect(router.routeQueue.length, 1);
    expect(router.routeQueue.root, same(c));
    expect(router.routeQueue.current, same(c));
    expect(a.isCompleted, true);
    expect(b.isCompleted, true);

    await tester.pumpAndSettle();
    expect(find.text('/c'), findsOneWidget);
    expect(find.text('/b'), findsNothing);
    expect(router.canPop(), false);
    expect(await a.popped, null);
    expect(c.isCompleted, false);

    final d = harness.action('/a').pushAndRemoveUntil((_) => false);
    await tester.pumpAndSettle();
    expect(await c.popped, null);
    expect(find.text('/a'), findsOneWidget);
    expect(router.routeQueue.length, 1);
    expect(router.routeQueue.current, same(d));
  });

  testWidgets('goRemoveAll removes everything and makes the new page root', (
    tester,
  ) async {
    final harness = _Harness();
    final router = harness.router;

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();

    final root = router.routeQueue.root!;
    final a = router.go('/a');
    await tester.pumpAndSettle();
    final b = router.go('/b');
    await tester.pumpAndSettle();

    final action = harness.action('/c');
    final c = action.goRemoveAll();

    expect(router.routeQueue.length, 1);
    expect(router.routeQueue.root, same(c));
    expect(router.routeQueue.current, same(c));
    expect(root.isCompleted, true);
    expect(a.isCompleted, true);
    expect(b.isCompleted, true);
    expect(() => action.goRemoveAll(), throwsStateError);

    await tester.pumpAndSettle();
    expect(find.text('/c'), findsOneWidget);
    expect(router.canPop(), false);
  });

  testWidgets('pushAndRemoveUntil keeps entries up to the first match', (
    tester,
  ) async {
    final harness = _Harness();
    final router = harness.router;

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();

    final root = router.routeQueue.root!;
    router.go('/a');
    await tester.pumpAndSettle();
    router.go('/b');
    await tester.pumpAndSettle();
    final a = router.routeQueue.root!.next!;
    final b = router.routeQueue.current!;

    final c = harness
        .action('/c')
        .pushAndRemoveUntil((entry) => entry.nPage.fullPath == '/');

    expect(router.routeQueue.length, 2);
    expect(router.routeQueue.root, same(root));
    expect(router.routeQueue.current, same(c));
    expect(root.isCompleted, false);
    expect(a.isCompleted, true);
    expect(b.isCompleted, true);

    await tester.pumpAndSettle();
    expect(find.text('/c'), findsOneWidget);
    expect(find.text('/a'), findsNothing);
    expect(find.text('/'), findsNothing);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('/'), findsOneWidget);
  });

  testWidgets('pushAndRemoveUntil keeps the stack when the top matches', (
    tester,
  ) async {
    final harness = _Harness();
    final router = harness.router;

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();

    router.go('/a');
    await tester.pumpAndSettle();
    final a = router.routeQueue.current!;

    final b = harness
        .action('/b')
        .pushAndRemoveUntil((entry) => entry.nPage.fullPath == '/a');

    expect(router.routeQueue.length, 3);
    expect(a.isCompleted, false);
    expect(router.routeQueue.current, same(b));

    await tester.pumpAndSettle();
    expect(find.text('/b'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('/a'), findsOneWidget);
  });

  testWidgets('pushAndRemoveUntil action is single use', (tester) async {
    final harness = _Harness();
    await tester.pumpWidget(MaterialApp.router(routerConfig: harness.router));
    await tester.pump();

    final action = harness.action('/a');
    action.pushAndRemoveUntil((_) => false);

    expect(() => action.pushAndRemoveUntil((_) => false), throwsStateError);
  });

  testWidgets('pushAndRemoveUntil during build applies after the frame', (
    tester,
  ) async {
    late _Harness harness;
    late RouterAction pending;
    harness = _Harness(
      onAInit: (context) {
        pending = harness.action('/b');
        pending.pushAndRemoveUntil((entry) => entry.nPage.fullPath == '/');
      },
    );
    final router = harness.router;

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();

    router.go('/a');
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text('/b'), findsOneWidget);
    expect(router.routeQueue.length, 2);
    expect(router.routeQueue.root!.nPage.fullPath, '/');
    expect(router.routeQueue.current!.nPage.fullPath, '/b');
  });

  testWidgets('removing the action entry before the frame cancels it', (
    tester,
  ) async {
    late _Harness harness;
    late RouterAction pending;
    harness = _Harness(
      onAInit: (context) {
        pending = harness.action('/b');
        pending.pushAndRemoveUntil((_) => false);
        pending.baseEntry.remove();
      },
    );
    final router = harness.router;

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();

    router.go('/a');
    await tester.pumpAndSettle();

    expect(find.text('/a'), findsOneWidget);
    expect(router.routeQueue.length, 2);
    expect(router.routeQueue.current!.nPage.fullPath, '/a');
  });

  Future<_DialogHandle> openDialog(
    WidgetTester tester,
    NRouter router, {
    String text = 'dialog',
  }) async {
    final context = router.routerDelegate.navigatorKey.currentContext!;
    final handle = _DialogHandle();
    handle.future = showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(content: Text(text)),
    ).whenComplete(() => handle.closed = true);
    await tester.pumpAndSettle();
    expect(find.text(text), findsOneWidget);
    return handle;
  }

  testWidgets('pushAndRemoveUntil closes a dialog above removed pages', (
    tester,
  ) async {
    final harness = _Harness();
    final router = harness.router;

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();
    router.go('/a');
    await tester.pumpAndSettle();
    final dialog = await openDialog(tester, router);

    final c = harness
        .action('/c')
        .pushAndRemoveUntil((entry) => entry.nPage.fullPath == '/');
    await tester.pumpAndSettle();

    expect(dialog.closed, true);
    expect(find.text('dialog', skipOffstage: false), findsNothing);
    expect(find.text('/c'), findsOneWidget);
    expect(router.routeQueue.current, same(c));
  });

  testWidgets('pushAndRemoveUntil closes a dialog above the kept page', (
    tester,
  ) async {
    final harness = _Harness();
    final router = harness.router;

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();
    final dialog = await openDialog(tester, router);

    harness
        .action('/c')
        .pushAndRemoveUntil((entry) => entry.nPage.fullPath == '/');
    await tester.pumpAndSettle();

    expect(dialog.closed, true);
    expect(find.text('dialog', skipOffstage: false), findsNothing);
    expect(find.text('/c'), findsOneWidget);
    expect(router.routeQueue.length, 2);
  });

  testWidgets('pushAndRemoveUntil((_) => false) closes a dialog', (
    tester,
  ) async {
    final harness = _Harness();
    final router = harness.router;

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();
    router.go('/a');
    await tester.pumpAndSettle();
    final dialog = await openDialog(tester, router);

    harness.action('/c').pushAndRemoveUntil((_) => false);
    await tester.pumpAndSettle();

    expect(dialog.closed, true);
    expect(find.text('dialog', skipOffstage: false), findsNothing);
    expect(find.text('/c'), findsOneWidget);
    expect(router.routeQueue.length, 1);
  });

  testWidgets('pushAndRemoveUntil closes dialogs below removed pages', (
    tester,
  ) async {
    final harness = _Harness();
    final router = harness.router;

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();
    final dialog = await openDialog(tester, router);
    router.go('/a');
    await tester.pumpAndSettle();

    harness
        .action('/c')
        .pushAndRemoveUntil((entry) => entry.nPage.fullPath == '/');
    await tester.pumpAndSettle();

    expect(dialog.closed, true);
    expect(find.text('dialog', skipOffstage: false), findsNothing);
    expect(find.text('/c'), findsOneWidget);
    expect(router.routeQueue.length, 2);
  });

  testWidgets('pushAndRemoveUntil keeps dialogs below the kept page', (
    tester,
  ) async {
    final harness = _Harness();
    final router = harness.router;

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();
    final dialog = await openDialog(tester, router);
    router.go('/a');
    await tester.pumpAndSettle();

    harness
        .action('/c')
        .pushAndRemoveUntil((entry) => entry.nPage.fullPath == '/a');
    await tester.pumpAndSettle();

    expect(dialog.closed, false);
    expect(find.text('/c'), findsOneWidget);
    expect(router.routeQueue.length, 3);
  });
}
