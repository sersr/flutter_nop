import 'package:flutter/widgets.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Controller extends ProviderBase {
  _Controller(this.id, this.events);

  final int id;
  final List<String> events;

  @override
  void onDispose() => events.add('dispose:$id');
}

final class _Listenable extends ChangeNotifier {
  _Listenable(this.events);

  final List<String> events;
  var disposed = false;

  @override
  void dispose() {
    disposed = true;
    events.add('notifier:dispose');
    super.dispose();
  }
}

void main() {
  test('caches per creator and key and disposes in reverse creation order', () {
    final events = <String>[];
    final creator = PageInstanceCreator<_Controller>(
      () => _Controller(events.length, events),
    );
    final paramsCreator = PageInstanceCreatorParams<_Controller, String>(
      (name) => _Controller(name.codeUnitAt(0), events),
    );
    final scope = PageScope(debugLabel: 'test');

    final first = creator.read(scope);
    expect(identical(creator.read(scope), first), isTrue);
    expect(creator.value(scope), same(first));

    final a = paramsCreator.read(scope, 'a');
    final b = paramsCreator.read(scope, 'b');
    expect(identical(paramsCreator.read(scope, 'a'), a), isTrue);
    expect(identical(a, b), isFalse);

    scope.addCleanup(() => events.add('cleanup:last'));

    scope.dispose();
    expect(scope.isDisposed, isTrue);
    expect(events, ['cleanup:last', 'dispose:98', 'dispose:97', 'dispose:0']);
    expect(() => creator.read(scope), throwsStateError);
    scope.dispose();
  });

  test('disposes ChangeNotifier and cleans up late registrations', () {
    final events = <String>[];
    final listenableCreator = PageInstanceCreator<_Listenable>(
      () => _Listenable(events),
    );
    final scope = PageScope();
    final listenable = listenableCreator.read(scope);
    expect(listenable.disposed, isFalse);

    scope.dispose();
    expect(listenable.disposed, isTrue);

    scope.addCleanup(() => events.add('late'));
    expect(events, ['notifier:dispose', 'late']);
  });

  test('group separates cache entries', () {
    var created = 0;
    final creator = PageInstanceCreator<_Controller>(
      () => _Controller(++created, []),
    );
    final paramsCreator = PageInstanceCreatorParams<_Controller, String>(
      (name) => _Controller(name.codeUnitAt(0) + created++, []),
    );
    final scope = PageScope();

    final a = creator.read(scope, group: 'a');
    final b = creator.read(scope, group: 'b');
    expect(identical(a, b), isFalse);
    expect(creator.value(scope, group: 'a'), same(a));
    expect(creator.value(scope, group: 'b'), same(b));
    expect(creator.value(scope), isNull);

    final x = paramsCreator.read(scope, 'x', group: 'a');
    expect(paramsCreator.read(scope, 'x', group: 'b'), isNot(same(x)));
    expect(paramsCreator.value(scope, 'x', group: 'a'), same(x));
    expect(paramsCreator.value(scope, 'x', group: 'b'), isNot(same(x)));
    scope.dispose();
  });

  testWidgets('context reads resolve group from the route entry by default', (
    tester,
  ) async {
    var created = 0;
    final creator = PageInstanceCreator<_Controller>(
      () => _Controller(++created, []),
    );
    late BuildContext pageContext;

    await tester.pumpWidget(
      ProviderContainer(
        child: Builder(
          builder: (context) {
            pageContext = context;
            return const SizedBox();
          },
        ),
      ),
    );

    final auto = pageContext.readPage(creator);
    expect(identical(pageContext.readPage(creator), auto), isTrue);
    expect(pageContext.maybePageScope, isNotNull);

    final grouped = pageContext.readPage(creator, group: 'editor');
    expect(identical(grouped, auto), isFalse);
    expect(identical(pageContext.readPage(creator, group: 'editor'), grouped),
        isTrue);

    final noAuto = pageContext.readPage(creator, autoGroup: false);
    expect(identical(noAuto, auto), isTrue);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ProviderContainer disposes owned objects when the page leaves', (
    tester,
  ) async {
    final events = <String>[];
    final creator = PageInstanceCreator<_Controller>(
      () => _Controller(1, events),
    );

    await tester.pumpWidget(
      ProviderContainer(
        child: Builder(
          builder: (context) {
            creator.read(context.pageScope);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(events, isEmpty);

    await tester.pumpWidget(const SizedBox());
    expect(events, ['dispose:1']);
  });

  testWidgets('ProviderContainer owns a PageScope exposed through context', (
    tester,
  ) async {
    final events = <String>[];
    final creator = PageInstanceCreator<_Controller>(
      () => _Controller(7, events),
    );
    final paramsCreator = PageInstanceCreatorParams<_Controller, String>(
      (name) => _Controller(name.codeUnitAt(0), events),
    );
    late PageScope scope;

    await tester.pumpWidget(
      ProviderContainer(
        child: Builder(
          builder: (context) {
            scope = context.pageScope;
            expect(context.maybePageScope, same(scope));
            final controller = context.readPage(creator);
            expect(identical(context.readPage(creator), controller), isTrue);
            final a = context.readPageParams(paramsCreator, 'a');
            expect(
              identical(context.readPageParams(paramsCreator, 'a'), a),
              isTrue,
            );
            return const SizedBox();
          },
        ),
      ),
    );

    expect(scope.isDisposed, isFalse);
    expect(events, isEmpty);

    await tester.pumpWidget(const SizedBox());
    expect(scope.isDisposed, isTrue);
    expect(events, ['dispose:97', 'dispose:7']);
  });

  testWidgets('overlay route falls back to the page scope through navigator', (
    tester,
  ) async {
    final events = <String>[];
    final creator = PageInstanceCreator<_Controller>(
      () => _Controller(9, events),
    );
    late BuildContext pageContext;
    late BuildContext dialogContext;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Navigator(
          onGenerateRoute: (_) => PageRouteBuilder(
            pageBuilder: (context, animation, secondaryAnimation) {
              return ProviderContainer(
                child: Builder(
                  builder: (context) {
                    pageContext = context;
                    return const SizedBox();
                  },
                ),
              );
            },
          ),
        ),
      ),
    );

    final pageScope = pageContext.pageScope;
    final controller = pageContext.readPage(creator);

    Navigator.of(pageContext).push(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) {
          dialogContext = context;
          return const SizedBox();
        },
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(PageScope.maybeOf(dialogContext), same(pageScope));
    expect(dialogContext.maybePageScope, same(pageScope));
    expect(identical(dialogContext.readPage(creator), controller), isTrue);

    await tester.pumpWidget(const SizedBox());
    expect(pageScope.isDisposed, isTrue);
    expect(events, ['dispose:9']);
  });

  testWidgets(
    'nested navigator overlay falls back through the root navigator',
    (tester) async {
      late BuildContext pageContext;
      late BuildContext dialogContext;
      final nestedKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Navigator(
            onGenerateRoute: (_) => PageRouteBuilder(
              pageBuilder: (context, animation, secondaryAnimation) {
                return ProviderContainer(
                  child: Builder(
                    builder: (context) {
                      pageContext = context;
                      return Navigator(
                        key: nestedKey,
                        onGenerateRoute: (_) => PageRouteBuilder(
                          pageBuilder:
                              (context, animation, secondaryAnimation) {
                                return const SizedBox();
                              },
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ),
      );

      final pageScope = pageContext.pageScope;
      nestedKey.currentState!.push(
        PageRouteBuilder(
          pageBuilder: (context, animation, secondaryAnimation) {
            dialogContext = context;
            return const SizedBox();
          },
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(PageScope.maybeOf(dialogContext), same(pageScope));

      await tester.pumpWidget(const SizedBox());
      expect(pageScope.isDisposed, isTrue);
    },
  );

  test('shared creators ref-count across page scopes', () {
    final events = <String>[];
    var created = 0;
    final creator = PageInstanceCreator<_Controller>.shared(
      () => _Controller(++created, events),
    );
    final paramsCreator = PageInstanceCreatorParams<_Controller, String>.shared(
      (name) => _Controller(name.codeUnitAt(0), events),
    );
    final scopeA = PageScope(debugLabel: 'a');
    final scopeB = PageScope(debugLabel: 'b');

    final a1 = creator.read(scopeA);
    final a2 = creator.read(scopeB);
    expect(identical(a1, a2), isTrue);
    expect(identical(creator.read(scopeA), a1), isTrue);
    expect(
      identical(
        paramsCreator.read(scopeA, 'x'),
        paramsCreator.read(scopeB, 'x'),
      ),
      isTrue,
    );
    expect(
      identical(
        paramsCreator.read(scopeA, 'x'),
        paramsCreator.read(scopeB, 'y'),
      ),
      isFalse,
    );

    scopeA.dispose();
    expect(events, isEmpty);
    expect(creator.value(scopeB), same(a1));

    scopeB.dispose();
    expect(events, ['dispose:121', 'dispose:120', 'dispose:1']);

    final scopeC = PageScope(debugLabel: 'c');
    final c = creator.read(scopeC);
    expect(identical(c, a1), isFalse);
    expect(c.id, 2);
    scopeC.dispose();
    expect(events, ['dispose:121', 'dispose:120', 'dispose:1', 'dispose:2']);
  });

  testWidgets('shared creator releases after the last page container exits', (
    tester,
  ) async {
    final events = <String>[];
    var created = 0;
    final creator = PageInstanceCreator<_Controller>.shared(
      () => _Controller(++created, events),
    );
    late _Controller first;
    late _Controller second;

    Widget page(int which) {
      return ProviderContainer(
        child: Builder(
          builder: (context) {
            final controller = context.readPage(creator);
            if (which == 1) {
              first = controller;
            } else {
              second = controller;
            }
            return const SizedBox();
          },
        ),
      );
    }

    await tester.pumpWidget(Column(children: [page(1), page(2)]));
    expect(identical(first, second), isTrue);
    expect(events, isEmpty);

    await tester.pumpWidget(Column(children: [page(2)]));
    expect(events, isEmpty);
    expect(identical(first, second), isTrue);

    await tester.pumpWidget(const SizedBox());
    expect(events, ['dispose:1']);

    await tester.pumpWidget(page(2));
    expect(events, ['dispose:1']);
    expect(created, 2);

    await tester.pumpWidget(const SizedBox());
    expect(events, ['dispose:1', 'dispose:2']);
  });

  test(
    'PageInstanceCreator drives ProviderBase init and disposal lifecycle',
    () {
      final events = <String>[];
      final creator = PageInstanceCreator<_ScopeLifecycle>(
        () => _ScopeLifecycle(events),
      );
      final scope = PageScope();
      final controller = creator.read(scope);

      expect(controller.mounted, isTrue);
      expect(controller.mountedInInit, isTrue);
      expect(events, ['init']);

      scope.dispose();
      expect(controller.mounted, isFalse);
      expect(events, ['init', 'dispose:unmounted']);
    },
  );

  test(
    'shared ProviderBase keeps its dependency through watchProvider(this)',
    () {
      final events = <String>[];
      late PageInstanceCreator<_ScopeDependency> dependencyCreator;
      final ownerCreator = PageInstanceCreator<_ScopeOwner>.shared(() {
        return _ScopeOwner(dependencyCreator, events);
      });
      dependencyCreator = PageInstanceCreator<_ScopeDependency>.shared(
        () => _ScopeDependency(events),
      );

      final scopeA = PageScope(debugLabel: 'a');
      final scopeB = PageScope(debugLabel: 'b');
      final ownerA = ownerCreator.read(scopeA);
      final ownerB = ownerCreator.read(scopeB);
      expect(identical(ownerA, ownerB), isTrue);
      expect(identical(ownerA.dependency, ownerA.dependency), isTrue);
      expect(events, ['dep:init', 'owner:init']);

      scopeA.dispose();
      expect(events, ['dep:init', 'owner:init']);

      scopeB.dispose();
      expect(events, [
        'dep:init',
        'owner:init',
        'owner:dispose',
        'dep:dispose',
      ]);
    },
  );

  test('watchProvider resolves autoGroup from the owner page scope', () {
    final deps = <_ScopeDependency>[];
    final dependencyCreator = PageInstanceCreator<_ScopeDependency>.shared(
      () {
        final dependency = _ScopeDependency([]);
        deps.add(dependency);
        return dependency;
      },
    );
    final ownerCreator = PageInstanceCreator<_ScopeOwner>(
      () => _ScopeOwner(dependencyCreator, []),
    );

    final scopeA = PageScope(debugLabel: 'a', groupId: 'g1');
    final scopeB = PageScope(debugLabel: 'b', groupId: 'g1');
    final scopeC = PageScope(debugLabel: 'c', groupId: 'g2');

    final ownerA = ownerCreator.read(scopeA);
    final ownerB = ownerCreator.read(scopeB);
    final ownerC = ownerCreator.read(scopeC);

    expect(deps, hasLength(2));
    expect(identical(ownerA.dependency, ownerB.dependency), isTrue);
    expect(identical(ownerA.dependency, ownerC.dependency), isFalse);

    final scopeD = PageScope(debugLabel: 'd', groupId: 'g1');
    final ownerD = ownerCreator.read(scopeD);
    final explicitCreator = PageInstanceCreator<_ScopeOwner>(
      () => _ScopeOwner(dependencyCreator, [], group: 'g2'),
    );
    final explicit = explicitCreator.read(
      PageScope(debugLabel: 'e', groupId: 'g1'),
    );
    expect(identical(ownerD.dependency, ownerA.dependency), isTrue);
    expect(identical(explicit.dependency, ownerC.dependency), isTrue);

    final noAutoCreator = PageInstanceCreator<_ScopeOwner>(
      () => _ScopeOwner(dependencyCreator, [], autoGroup: false),
    );
    final noAuto = noAutoCreator.read(
      PageScope(debugLabel: 'f', groupId: 'g1'),
    );
    expect(identical(noAuto.dependency, ownerA.dependency), isFalse);
    expect(deps, hasLength(3));

    scopeA.dispose();
    scopeB.dispose();
    scopeC.dispose();
    scopeD.dispose();
  });
}

final class _ScopeLifecycle extends ProviderBase {
  _ScopeLifecycle(this.events);

  final List<String> events;
  bool? mountedInInit;

  @override
  void onInit() {
    mountedInInit = mounted;
    events.add('init');
  }

  @override
  void onDispose() {
    events.add(mounted ? 'dispose:mounted' : 'dispose:unmounted');
  }
}

final class _ScopeDependency extends ProviderBase {
  _ScopeDependency(this.events);

  final List<String> events;

  @override
  void onInit() => events.add('dep:init');

  @override
  void onDispose() => events.add('dep:dispose');
}

final class _ScopeOwner extends ProviderBase {
  _ScopeOwner(
    this.dependencyCreator,
    this.events, {
    this.group,
    this.autoGroup = true,
  });

  final PageInstanceCreator<_ScopeDependency> dependencyCreator;
  final List<String> events;
  final Object? group;
  final bool autoGroup;
  late _ScopeDependency dependency;

  @override
  void onInit() {
    dependency = dependencyCreator.watchProvider(
      this,
      group: group,
      autoGroup: autoGroup,
    );
    events.add('owner:init');
  }

  @override
  void onDispose() => events.add('owner:dispose');
}
