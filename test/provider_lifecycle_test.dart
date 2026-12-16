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
InstanceCreator<Box> newBox() => InstanceCreator<Box>((ref) => Box());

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

      // A full grace after the last read.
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

  test('同一读者两次读复用同一对象，不会每次重建', () {
    fakeAsync((async) {
      final box = newBox();
      final ref = Ref();

      final a = box.watchRef(ref);
      final b = box.watchRef(ref);
      expect(identical(a, b), isTrue);
      expect(created, hasLength(1));

      ref.dispose();
    });
  });

  test('有读者时跨宽限期不释放，再读取回同一对象', () {
    fakeAsync((async) {
      final box = newBox();
      final ref = Ref();
      final a = box.watchRef(ref);

      async.elapse(const Duration(seconds: 6));
      expect(disposed, isEmpty);

      final b = box.watchRef(ref);
      expect(identical(a, b), isTrue);
      expect(created, hasLength(1));

      ref.dispose();
    });
  });

  test('多个读者：最后一个释放前不关闭', () {
    fakeAsync((async) {
      final box = newBox();
      final first = Ref();
      final a = box.watchRef(first);
      async.elapse(const Duration(seconds: 6));

      final second = Ref();
      final b = box.watchRef(second);
      expect(identical(a, b), isTrue);
      expect(created, hasLength(1));

      async.elapse(const Duration(seconds: 30));
      expect(disposed, isEmpty);

      // 还有一个读者：保持不动
      second.dispose();
      async.elapse(const Duration(seconds: 6));
      expect(disposed, isEmpty);

      // 谁都不读了: 一个 grace 之后关闭
      first.dispose();
      async.elapse(const Duration(seconds: 6));
      expect(disposed, [a]);
    });
  });

  test('有读者时 read 不改动任何状态', () {
    fakeAsync((async) {
      final box = newBox();
      final reader = Ref();
      final a = box.watchRef(reader);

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
      final ref = Ref();
      final a = box.watchRef(ref);

      ref.dispose();
      async.elapse(const Duration(seconds: 6));
      expect(disposed, [a]);

      final b = box.watchRef(ref);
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
