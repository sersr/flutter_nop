import 'package:flutter/widgets.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('creates and recomputes independent instances per params', () async {
    final source = ValueNotifierRef(10);
    var built = 0;
    final creator = MultiNotifierRef<int, String>((ref) {
      built++;
      return source.watchRef(ref) + ref.params.codeUnitAt(0);
    });
    final a = Ref();
    final b = Ref();

    expect(creator.watchRef(a, 'a'), 107);
    expect(creator.watchRef(b, 'b'), 108);
    expect(built, 2);

    expect(creator.watchRef(a, 'a'), 107);
    expect(built, 2);
    expect(creator.length, 2);
    expect(creator.contains('a'), isTrue);
    expect(creator.value('a'), 107);

    source.value = 20;
    await Future<void>.delayed(Duration.zero);

    expect(creator.watchRef(a, 'a'), 117);
    expect(creator.watchRef(b, 'b'), 118);
    expect(built, 4);

    expect(creator.disposeKey('a'), isTrue);
    expect(creator.contains('a'), isFalse);
    expect(creator.value('a'), isNull);
    expect(creator.length, 1);

    creator.dispose();
    expect(creator.isEmpty, isTrue);
  });

  test('keys isolate by group while sharing params', () async {
    var built = 0;
    final creator = MultiNotifierRef<int, String>((ref) {
      built++;
      return ref.params.length;
    });

    expect(creator.watchRef(Ref(), 'a', group: 'g1'), 1);
    expect(creator.watchRef(Ref(), 'a', group: 'g2'), 1);
    expect(built, 2);
    creator.dispose();
  });

  testWidgets('watch(context) rebuilds only nodes whose upstream changed', (
    tester,
  ) async {
    final source = ValueNotifierRef(1);
    final creator = MultiNotifierRef<int, String>(
      (ref) => source.watchRef(ref) + ref.params.length,
    );
    var buildsA = 0;
    var buildsB = 0;
    final refA = Ref();
    final refB = Ref();

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            Ns((context, ref) {
              buildsA++;
              return Text('${creator.watch(context, 'a')}');
            }),
            Ns((context, ref) {
              buildsB++;
              return Text('${creator.watch(context, 'ab')}');
            }),
          ],
        ),
      ),
    );
    expect([buildsA, buildsB], [1, 1]);

    source.value = 2;
    await tester.pump();
    await tester.pump();
    expect([buildsA, buildsB], [2, 2]);
    expect(creator.watchRef(refA, 'a'), 3);
    expect(creator.watchRef(refB, 'ab'), 4);

    creator.dispose();
  });

  test('releases node immediately when the last ref detaches', () async {
    final source = ValueNotifierRef(1);
    var built = 0;
    final creator = MultiNotifierRef<int, String>((ref) {
      built++;
      return source.watchRef(ref) + ref.params.length;
    });
    final ref = Ref();

    expect(creator.watchRef(ref, 'a'), 2);
    expect(creator.length, 1);

    ref.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(creator.isEmpty, isTrue);
    expect(creator.value('a'), isNull);

    source.value = 10;
    await Future<void>.delayed(Duration.zero);
    expect(built, 1);
    expect(creator.isEmpty, isTrue);
  });

  testWidgets('unmounting the watching widget releases the node immediately', (
    tester,
  ) async {
    final creator = MultiNotifierRef<int, String>(
      (ref) => ref.params.length,
    );

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Ns((context, ref) {
          return Text('${creator.watch(context, 'a')}');
        }),
      ),
    );
    expect(creator.length, 1);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(creator.isEmpty, isTrue);
  });
}
