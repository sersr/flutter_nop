import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'derived NotifierRef skips equal values on microtask recompute',
    () async {
      final source = ValueNotifierRef(0);
      final even = ((Ref ref) => source.watchRef(ref).isEven).val;
      var published = 0;
      final ref = Ref(onChanged: () => published++);

      expect(even.watchRef(ref), isTrue);
      await pumpEventQueue();
      published = 0;

      source.value = 2;
      await pumpEventQueue();
      expect(even.value, isTrue);
      expect(published, 0);

      source.value = 3;
      await pumpEventQueue();
      expect(even.value, isFalse);
      expect(published, 1);

      even.dispose();
      ref.dispose();
    },
  );

  test('derived NotifierRef skips equal values on sync recompute', () {
    final source = ValueNotifierRef(0);
    final even = ((Ref ref) => source.watchRef(ref).isEven).val;
    var published = 0;
    final ref = Ref(onChanged: () => published++);

    expect(even.watchRef(ref), isTrue);
    published = 0;

    source.value = 2;
    expect(even.value, isTrue);
    expect(published, 0);

    source.value = 3;
    expect(even.value, isFalse);
    expect(published, 1);

    even.dispose();
    ref.dispose();
  });

  test('derived NotifierRef treats null as an initialized value', () async {
    final source = ValueNotifierRef(0);
    final nullable = ((Ref ref) {
      final value = source.watchRef(ref);
      return value.isEven ? null : value;
    }).val;
    var published = 0;
    final ref = Ref(onChanged: () => published++);

    expect(nullable.watchRef(ref), isNull);
    await pumpEventQueue();
    published = 0;

    source.value = 2;
    await pumpEventQueue();
    expect(nullable.value, isNull);
    expect(published, 0);

    source.value = 3;
    await pumpEventQueue();
    expect(nullable.value, 3);
    expect(published, 1);

    nullable.dispose();
    ref.dispose();
  });

  test('derived NotifierRefAsync skips equal values', () async {
    final source = ValueNotifierRef(0);
    final even = ((Ref ref) async => source.watchRef(ref).isEven).val;
    var published = 0;
    final ref = Ref(onChanged: () => published++);

    expect(await even.valueAsync, isTrue);
    expect(even.watchRef(ref), isTrue);
    await pumpEventQueue();
    published = 0;

    source.value = 2;
    await pumpEventQueue();
    expect(await even.valueAsync, isTrue);
    expect(published, 0);

    source.value = 3;
    await pumpEventQueue();
    expect(await even.valueAsync, isFalse);
    expect(published, 1);

    even.dispose();
    ref.dispose();
  });

  test('derived NotifierRef refresh still publishes an equal value', () async {
    final source = ValueNotifierRef(2);
    final even = ((Ref ref) => source.watchRef(ref).isEven).val;
    var published = 0;
    final ref = Ref(onChanged: () => published++);

    expect(even.watchRef(ref), isTrue);
    await pumpEventQueue();
    published = 0;

    even.refresh();
    await pumpEventQueue();
    expect(published, 1);

    even.dispose();
    ref.dispose();
  });
}
