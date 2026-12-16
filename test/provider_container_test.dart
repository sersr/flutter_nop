import 'package:flutter/widgets.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

final class Payload extends ProviderBase {
  Payload(this.id, this.disposed);
  final int id;
  final List<Payload> disposed;

  @override
  void onDispose() => disposed.add(this);
}

final class Holder extends ProviderBase {
  Holder(this.boxCreator, {this.watchBox = true}) {
    if (watchBox) boxCreator.watchProvider(this);
  }

  final InstanceCreator<Payload> boxCreator;
  final bool watchBox;
}

final class _ScopeProbe with ContainerManagedMixin {
  var disposed = false;

  @override
  void onLastManagerRemoved() {
    disposed = true;
  }
}

Widget _wrap(Widget child) {
  return Directionality(textDirection: TextDirection.ltr, child: child);
}

void main() {
  testWidgets(
    'ProviderContainer keeps a watched provider and disposes it on unmount',
    (tester) async {
      final disposed = <Payload>[];
      var created = 0;
      final creator = InstanceCreator<Payload>((ref) {
        created++;
        return Payload(created, disposed);
      });

      await tester.pumpWidget(
        _wrap(
          ProviderContainer(
            child: Builder(
              builder: (context) => Text('${creator.watch(context).id}'),
            ),
          ),
        ),
      );

      expect(find.text('1'), findsOneWidget);
      expect(created, 1);
      expect(disposed, isEmpty);

      // A rebuild reuses the same instance; the container owns it.
      await tester.pumpWidget(
        _wrap(
          ProviderContainer(
            child: Builder(
              builder: (context) => Text('${creator.watch(context).id}'),
            ),
          ),
        ),
      );
      expect(created, 1);

      await tester.pumpWidget(const SizedBox());
      expect(disposed.length, 1);
      expect(creator.value(), isNull);
    },
  );

  testWidgets('two containers share a provider until the last one is gone', (
    tester,
  ) async {
    final disposed = <Payload>[];
    final creator = InstanceCreator<Payload>((ref) => Payload(1, disposed));

    Widget page({required bool first, required bool second}) {
      return _wrap(
        Column(
          children: [
            if (first)
              ProviderContainer(
                key: const ValueKey('first'),
                child: Builder(
                  builder: (context) => Text('a${creator.watch(context).id}'),
                ),
              ),
            if (second)
              ProviderContainer(
                key: const ValueKey('second'),
                child: Builder(
                  builder: (context) => Text('b${creator.watch(context).id}'),
                ),
              ),
          ],
        ),
      );
    }

    await tester.pumpWidget(page(first: true, second: true));
    expect(disposed, isEmpty);

    await tester.pumpWidget(page(first: false, second: true));
    expect(disposed, isEmpty);
    expect(creator.value(), isNotNull);

    await tester.pumpWidget(page(first: false, second: false));
    expect(disposed.length, 1);
    expect(creator.value(), isNull);
  });

  testWidgets(
    'mutual watchProvider(this) between providers is released by the container',
    (tester) async {
      final disposed = <Payload>[];
      final aCreator = InstanceCreator<Payload>((ref) => Payload(1, disposed));
      final bCreator = InstanceCreator<Payload>((ref) => Payload(2, disposed));

      await tester.pumpWidget(
        _wrap(
          ProviderContainer(
            child: Builder(
              builder: (context) {
                final a = aCreator.watch(context);
                final b = bCreator.watchProvider(a);
                // b watches a back through watchProvider(this): the cycle must not pin
                // either provider once the container is gone.
                aCreator.watchProvider(b);
                return Text('${a.id}-${b.id}');
              },
            ),
          ),
        ),
      );

      expect(find.text('1-2'), findsOneWidget);
      expect(disposed, isEmpty);

      await tester.pumpWidget(const SizedBox());
      expect(disposed.map((p) => p.id).toSet(), {1, 2});
      expect(aCreator.value(), isNull);
      expect(bCreator.value(), isNull);
    },
  );

  testWidgets(
    'a provider reading another through watchProvider(this) releases it on unmount',
    (tester) async {
      final disposed = <Payload>[];
      final aCreator = InstanceCreator<Payload>((ref) => Payload(1, disposed));
      final bCreator = InstanceCreator<Payload>((ref) => Payload(2, disposed));

      await tester.pumpWidget(
        _wrap(
          ProviderContainer(
            child: Builder(
              builder: (context) {
                final a = aCreator.watch(context);
                final b = bCreator.watchProvider(a);
                return Text('${a.id}-${b.id}');
              },
            ),
          ),
        ),
      );

      expect(find.text('1-2'), findsOneWidget);
      expect(disposed, isEmpty);

      await tester.pumpWidget(const SizedBox());
      expect(disposed.map((p) => p.id).toSet(), {1, 2});
      expect(aCreator.value(), isNull);
      expect(bCreator.value(), isNull);
    },
  );

  testWidgets(
    'watchProvider(this) dependencies sync to the owner container',
    (tester) async {
      final disposed = <Payload>[];
      final boxCreator = InstanceCreator<Payload>(
        (ref) => Payload(1, disposed),
      );
      final holderCreator = InstanceCreator<Holder>(
        (ref) => Holder(boxCreator),
      );

      Widget page({required bool first, required bool second}) {
        return _wrap(
          Column(
            children: [
              if (first)
                ProviderContainer(
                  key: const ValueKey('holder-scope'),
                  child: Builder(
                    builder: (context) =>
                        Text('${holderCreator.watch(context)}'),
                  ),
                ),
              if (second)
                ProviderContainer(
                  key: const ValueKey('box-scope'),
                  child: Builder(
                    builder: (context) =>
                        Text('${boxCreator.watch(context).id}'),
                  ),
                ),
            ],
          ),
        );
      }

      await tester.pumpWidget(page(first: true, second: true));
      expect(disposed, isEmpty);

      // The holder's container closes the holder; the box stays owned by its own
      // remaining container.
      await tester.pumpWidget(page(first: false, second: true));
      expect(disposed, isEmpty);
      expect(holderCreator.value(), isNull);
      expect(boxCreator.value(), isNotNull);

      await tester.pumpWidget(const SizedBox());
      expect(disposed.length, 1);
      expect(boxCreator.value(), isNull);
      expect(holderCreator.value(), isNull);
    },
  );

  testWidgets(
    'watchProvider(this) dependencies follow the container scope',
    (tester) async {
      final disposed = <Payload>[];
      final boxCreator = InstanceCreator<Payload>(
        (ref) => Payload(1, disposed),
      );
      var watchBox = true;
      final holderCreator = InstanceCreator<Holder>(
        (ref) => Holder(boxCreator, watchBox: watchBox),
      );

      await tester.pumpWidget(
        _wrap(
          ProviderContainer(
            child: Builder(
              builder: (context) => Text('${holderCreator.watch(context)}'),
            ),
          ),
        ),
      );
      expect(find.textContaining('Holder'), findsOneWidget);
      expect(boxCreator.value(), isNotNull);
      expect(disposed, isEmpty);

      // Replacing the ProviderBase drops its read edge, while the box stays
      // owned by the same container until the container unmounts.
      watchBox = false;
      holderCreator.refresh();
      await tester.pump();

      expect(disposed, isEmpty);
      expect(boxCreator.value(), isNotNull);

      await tester.pumpWidget(const SizedBox());
      expect(disposed.length, 1);
      expect(boxCreator.value(), isNull);
      expect(holderCreator.value(), isNull);
    },
  );

  testWidgets(
    'read() attaches to a ProviderContainer inside an element scope',
    (tester) async {
      final disposed = <Payload>[];
      final creator = InstanceCreator<Payload>((ref) => Payload(1, disposed));

      await tester.pumpWidget(
        _wrap(
          ProviderContainer(
            child: Ns((context, ref) => Text('${creator.read().id}')),
          ),
        ),
      );
      expect(find.text('1'), findsOneWidget);
      expect(disposed, isEmpty);

      // The container manager keeps the slot alive past the temporary grace.
      await tester.pump(const Duration(seconds: 6));
      expect(disposed, isEmpty);

      await tester.pumpWidget(const SizedBox());
      expect(disposed.length, 1);
      expect(creator.value(), isNull);
    },
  );

  testWidgets('read() outside a build scope is released after grace', (
    tester,
  ) async {
    final disposed = <Payload>[];
    final creator = InstanceCreator<Payload>((ref) => Payload(1, disposed));

    expect(creator.read().id, 1);
    expect(disposed, isEmpty);

    await tester.pump(const Duration(seconds: 6));
    expect(disposed.length, 1);
    expect(creator.value(), isNull);
  });

  testWidgets('read() inside .ns subscribes the element and rebuilds it', (
    tester,
  ) async {
    final source = 0.val;
    var created = 0;
    final creator = InstanceCreator<int>((ref) {
      created++;
      return source.watchRef(ref);
    });

    await tester.pumpWidget(
      _wrap(Ns((context, ref) => Text('${creator.read()}'))),
    );
    expect(find.text('0'), findsOneWidget);
    expect(created, 1);

    source.value = 1;
    await tester.pump();
    await tester.pump();
    expect(created, 2);
    expect(find.text('1'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Ns .value auto-hold attaches to the element manager', (
    tester,
  ) async {
    final disposed = <Payload>[];
    final creator = InstanceCreator<Payload>((ref) => Payload(1, disposed));

    // Build it through a temporary read: the grace timer is running and there
    // is no manager yet.
    expect(creator.read().id, 1);

    await tester.pumpWidget(
      _wrap(
        ProviderContainer(
          child: Ns((context, ref) => Text('${creator.value()!.id}')),
        ),
      ),
    );
    expect(find.text('1'), findsOneWidget);

    // The auto-held `.value` read attaches the Ns manager and cancels the
    // temporary read's countdown.
    await tester.pump(const Duration(seconds: 6));
    expect(disposed, isEmpty);

    await tester.pumpWidget(const SizedBox());
    expect(disposed.length, 1);
    expect(creator.value(), isNull);
  });

  testWidgets('Ns owns a manager and releases providers on unmount', (
    tester,
  ) async {
    final disposed = <Payload>[];
    final creator = InstanceCreator<Payload>((ref) => Payload(1, disposed));

    await tester.pumpWidget(
      _wrap(Ns((context, ref) => Text('${creator.watch(context).id}'))),
    );
    expect(find.text('1'), findsOneWidget);

    // The Ns manager keeps the slot alive past the legacy grace window.
    await tester.pump(const Duration(seconds: 6));
    expect(disposed, isEmpty);

    await tester.pumpWidget(const SizedBox());
    expect(disposed.length, 1);
    expect(creator.value(), isNull);
  });

  testWidgets('Ns manager covers reads in descendant contexts', (
    tester,
  ) async {
    final disposed = <Payload>[];
    final creator = InstanceCreator<Payload>((ref) => Payload(1, disposed));

    await tester.pumpWidget(
      _wrap(
        Ns(
          (context, ref) => Builder(
            builder: (context) => Text('${creator.watch(context).id}'),
          ),
        ),
      ),
    );
    expect(find.text('1'), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
    expect(disposed, isEmpty);

    await tester.pumpWidget(const SizedBox());
    expect(disposed.length, 1);
    expect(creator.value(), isNull);
  });

  test('later owner keeps earlier owned slot alive during manager disposal', () {
    final first = ContainerManager();
    final second = ContainerManager();
    final earlier = _ScopeProbe();
    final laterOwner = _ScopeProbe();

    earlier.attachManager(first);
    laterOwner.attachManager(first);
    laterOwner.attachOwned(earlier);
    laterOwner.attachManager(second);
    earlier.detachManager(second);

    first.dispose();
    expect(earlier.disposed, isFalse);
    expect(laterOwner.disposed, isFalse);

    second.dispose();
    expect(earlier.disposed, isTrue);
    expect(laterOwner.disposed, isTrue);
  });
}
