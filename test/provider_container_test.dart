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
    'mutual watch(this) between providers is released by the container',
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
                final b = bCreator.watch(a);
                // b watches a back through watch(this): the cycle must not pin
                // either provider once the container is gone.
                aCreator.watch(b);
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
    'a provider reading another through watch(this) shares container ownership',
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
                final b = bCreator.watch(a);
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
      return source.watch(ref);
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
}
