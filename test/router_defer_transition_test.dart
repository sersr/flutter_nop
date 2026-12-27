import 'dart:async';

import 'package:flutter_nop/router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ProbePage extends StatefulWidget {
  const _ProbePage({required this.label, this.onInit, this.onBuild});

  final String label;
  final void Function(BuildContext context)? onInit;
  final void Function(ModalRoute? route)? onBuild;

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
    widget.onBuild?.call(RouteQueueEntryScope.of(context));
    return Scaffold(body: Center(child: Text(widget.label)));
  }
}

RouteQueueEntryPage _builder(
  RouteQueueEntry entry, {
  required Future<void> Function()? detailTask,
  required void Function(ModalRoute? route) onDetailRoute,
  required void Function(ModalRoute? route) onPlainRoute,
}) {
  final path = entry.nPage.fullPath;
  final Widget child;
  if (path == '/detail') {
    child = _ProbePage(
      label: 'detail',
      onInit: (context) {
        final task = detailTask?.call();
        if (task != null) {
          RouteQueueEntry.of(context)?.holdTransition(task);
        }
      },
      onBuild: onDetailRoute,
    );
  } else if (path == '/plain') {
    child = _ProbePage(label: 'plain', onBuild: onPlainRoute);
  } else {
    child = const _ProbePage(label: 'home');
  }
  return NRouterPage(key: entry.pageKey, entry: entry, child: child);
}

class _Harness {
  _Harness({
    Future<void> Function()? detailTask,
    bool defer = true,
    Duration timeout = const Duration(milliseconds: 200),
  }) {
    RouteQueueEntryPage builder(RouteQueueEntry entry) {
      return _builder(
        entry,
        detailTask: detailTask,
        onDetailRoute: (route) => detailRoute = route,
        onPlainRoute: (route) => plainRoute = route,
      );
    }

    router = NRouter(
      rootPage: NPageMain(
        path: '/',
        pageBuilder: builder,
        pages: [
          NPage(
            path: 'detail',
            deferTransition: defer,
            transitionTimeout: timeout,
            pageBuilder: builder,
          ),
          NPage(path: 'plain', pageBuilder: builder),
        ],
      ),
    );
  }

  late final NRouter router;
  ModalRoute? detailRoute;
  ModalRoute? plainRoute;

  Animation<double> get detailAnimation =>
      (detailRoute! as TransitionRoute).animation!;
  Animation<double> get plainAnimation =>
      (plainRoute! as TransitionRoute).animation!;
}

void main() {
  testWidgets('deferTransition waits for the task before starting', (
    tester,
  ) async {
    final task = Completer<void>();
    final harness = _Harness(detailTask: () => task.future);

    await tester.pumpWidget(MaterialApp.router(routerConfig: harness.router));
    await tester.pump();
    expect(find.text('home'), findsOneWidget);

    harness.router.go('/detail');
    // Frame 1 builds/lays out the page while HeroController keeps it offstage.
    await tester.pump();
    expect(harness.detailRoute, isNotNull);
    // Frame 2 paints the page onstage.
    await tester.pump();

    // The page has rendered its first frame, but the transition is held at 0.
    expect(find.text('detail'), findsOneWidget);
    expect(harness.detailAnimation.value, 0.0);
    expect(harness.detailAnimation.status, AnimationStatus.dismissed);

    // Extra frames without the task do not start the transition.
    await tester.pump(const Duration(milliseconds: 50));
    expect(harness.detailAnimation.value, 0.0);
    expect(harness.detailAnimation.status, AnimationStatus.dismissed);

    task.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(harness.detailAnimation.status, AnimationStatus.forward);
    expect(harness.detailAnimation.value, greaterThan(0));

    await tester.pumpAndSettle();
    expect(harness.detailAnimation.status, AnimationStatus.completed);
  });

  testWidgets('deferTransition starts after transitionTimeout', (
    tester,
  ) async {
    final task = Completer<void>();
    final harness = _Harness(
      detailTask: () => task.future,
      timeout: const Duration(milliseconds: 100),
    );

    await tester.pumpWidget(MaterialApp.router(routerConfig: harness.router));
    await tester.pump();

    harness.router.go('/detail');
    await tester.pump();
    await tester.pump();
    expect(harness.detailAnimation.value, 0.0);
    expect(harness.detailAnimation.status, AnimationStatus.dismissed);

    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 50));
    expect(harness.detailAnimation.value, greaterThan(0));

    await tester.pumpAndSettle();
    expect(harness.detailAnimation.status, AnimationStatus.completed);

    // The pending task settling later is ignored.
    task.complete();
    await tester.pump();
  });

  testWidgets('failing holdTransition task does not block the transition', (
    tester,
  ) async {
    final harness = _Harness(
      detailTask: () => Future<void>.error(StateError('boom')),
    );

    await tester.pumpWidget(MaterialApp.router(routerConfig: harness.router));
    await tester.pump();

    harness.router.go('/detail');
    await tester.pump();
    await tester.pumpAndSettle();

    expect(harness.detailAnimation.status, AnimationStatus.completed);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pages without deferTransition start immediately', (
    tester,
  ) async {
    final task = Completer<void>();
    final harness = _Harness(detailTask: () => task.future, defer: false);

    await tester.pumpWidget(MaterialApp.router(routerConfig: harness.router));
    await tester.pump();

    harness.router.go('/detail');
    await tester.pump();
    expect(harness.detailAnimation.status, AnimationStatus.forward);

    await tester.pumpAndSettle();
    expect(harness.detailAnimation.status, AnimationStatus.completed);
  });

  testWidgets('popping while waiting cancels the deferred transition', (
    tester,
  ) async {
    final task = Completer<void>();
    final harness = _Harness(detailTask: () => task.future);

    await tester.pumpWidget(MaterialApp.router(routerConfig: harness.router));
    await tester.pump();

    harness.router.go('/detail');
    await tester.pump();
    await tester.pump();
    expect(harness.detailAnimation.value, 0.0);

    harness.router.pop();
    await tester.pumpAndSettle();
    expect(find.text('detail'), findsNothing);
    expect(find.text('home'), findsOneWidget);

    // The cancelled task settling later does not start anything.
    task.complete();
    await tester.pump();
    expect(harness.router.routeQueue.current?.path, '/');
    expect(harness.detailAnimation.status, isNot(AnimationStatus.forward));
  });
}