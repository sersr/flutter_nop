import 'package:fake_async/fake_async.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

/// Lifecycle of one provider slot: who holds the object, when it is rebuilt and
/// when it is released.
///
/// Timers are driven by [FakeAsync] so the cases stay deterministic and fast.
/// The finalizer path (`_onWeakGone`, an actually collected instance) is not
/// covered: a Dart test cannot force a collection, which is exactly why the
/// close decision is timer-driven in the first place.
final created = <Box>[];
final disposed = <Box>[];

final class Box extends ProviderBase {
  Box() {
    created.add(this);
  }

  @override
  void onDispose() => disposed.add(this);
}

/// A fresh cache per case, so the creator's entries never leak between tests.
InstanceCreator<Box, void> newBox() => InstanceCreator<Box, void>((ref) => Box());

void main() {
  setUp(() {
    created.clear();
    disposed.clear();
  });

  test('read 复用同一对象，每次读都把关闭倒计时重新计满', () {
    fakeAsync((async) {
      final box = newBox();
      final a = box.read();
      expect(created, hasLength(1));

      async.elapse(const Duration(seconds: 4));
      final b = box.read();
      expect(identical(a, b), isTrue);
      expect(created, hasLength(1));

      // T+8s: the deadline of the first read (T+5s) is gone, the restarted one
      // (T+9s) is not, so without the restart the object would already be out.
      async.elapse(const Duration(seconds: 4));
      expect(disposed, isEmpty);

      // A full afterDispose after the last read.
      async.elapse(const Duration(seconds: 2));
      expect(disposed, [a]);
    });
  });

  test('释放后再读会重建新对象', () {
    fakeAsync((async) {
      final box = newBox();
      final a = box.read();

      async.elapse(const Duration(seconds: 6));
      expect(disposed, [a]);

      final b = box.read();
      expect(identical(a, b), isFalse);
      expect(created, hasLength(2));
    });
  });

  // 旧实现在弱持有下每次读都会 __instance is! T 成立，从而新建一个对象再
  // 把旧的弱引用返回给调用方。
  test('弱读复用同一对象，不会每次重建', () {
    fakeAsync((async) {
      final box = newBox();
      final ref = Ref.weakRef();

      final a = box.hold(ref).value;
      final b = box.hold(ref).value;
      expect(identical(a, b), isTrue);
      expect(created, hasLength(1));

      ref.dispose();
    });
  });

  test('宽限期后降级为弱持有，再读取回同一对象', () {
    fakeAsync((async) {
      final box = newBox();
      final ref = Ref.weakRef();
      final a = box.hold(ref).value;

      async.elapse(const Duration(seconds: 6)); // 只剩弱引用 → 降级
      expect(disposed, isEmpty);

      final b = box.hold(ref).value;
      expect(identical(a, b), isTrue);
      expect(created, hasLength(1));

      ref.dispose();
    });
  });

  test('新的弱读者接手弱持有的对象，读者未释放就不关闭', () {
    fakeAsync((async) {
      final box = newBox();
      final weak = Ref.weakRef();
      final a = box.hold(weak).value;
      async.elapse(const Duration(seconds: 6)); // 降级

      final other = Ref.weakRef();
      final b = box.hold(other).value;
      expect(identical(a, b), isTrue);
      expect(created, hasLength(1));

      async.elapse(const Duration(seconds: 30));
      expect(disposed, isEmpty);

      // 还有弱读者: 只降级，不关闭
      other.dispose();
      async.elapse(const Duration(seconds: 6));
      expect(disposed, isEmpty);

      // 谁都不读了: 一个 afterDispose 之后关闭
      weak.dispose();
      async.elapse(const Duration(seconds: 6));
      expect(disposed, [a]);
    });
  });

  test('有弱读者时 read 不改动任何状态', () {
    fakeAsync((async) {
      final box = newBox();
      final reader = Ref.weakRef();
      final a = box.hold(reader).value;

      final b = box.read();
      expect(identical(a, b), isTrue);

      async.elapse(const Duration(seconds: 30));
      expect(disposed, isEmpty);

      reader.dispose();
      async.elapse(const Duration(seconds: 6));
      expect(disposed, [a]);
    });
  });

  test('关闭后旧的 handle 仍可读: 读回到 creator 重建', () {
    fakeAsync((async) {
      final box = newBox();
      final ref = Ref.weakRef();
      final handle = box.hold(ref);
      final a = handle.value;

      ref.dispose();
      async.elapse(const Duration(seconds: 6));
      expect(disposed, [a]);

      final b = handle.value;
      expect(identical(a, b), isFalse);
      expect(created, hasLength(2));
    });
  });

  test('关闭后 value() 返回 null，不会把槽位重新激活', () {
    fakeAsync((async) {
      final box = newBox();
      box.read();

      async.elapse(const Duration(seconds: 6));
      expect(box.value(), isNull);
      expect(created, hasLength(1));
    });
  });
}
