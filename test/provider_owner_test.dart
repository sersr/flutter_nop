import 'package:fake_async/fake_async.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

final disposedBoxes = <Box>[];
final disposedHolders = <Holder>[];

final class Box extends ProviderBase {
  @override
  void onDispose() => disposedBoxes.add(this);
}

final class Holder extends ProviderBase {
  Box? held;

  void holdBox(InstanceCreator<Box> creator) {
    held = creator.watch(this);
  }

  void holdNode(ValueListenableRefMixin<int> node) {
    node.watch(this);
  }

  @override
  void onDispose() => disposedHolders.add(this);
}

void main() {
  setUp(() {
    disposedBoxes.clear();
    disposedHolders.clear();
  });

  test('watch(this) holds a provider for the instance lifetime', () {
    fakeAsync((async) {
      final boxCreator = InstanceCreator<Box>((ref) => Box());
      final holderCreator = InstanceCreator<Holder>((ref) => Holder());
      final reader = Ref();

      final holder = holderCreator.watch(reader);
      holder.holdBox(boxCreator);
      final box = boxCreator.value();
      expect(box, isNotNull);

      async.elapse(const Duration(seconds: 10));
      expect(disposedBoxes, isEmpty);

      reader.dispose();
      async.elapse(const Duration(seconds: 6));
      async.flushMicrotasks();

      expect(disposedHolders, [holder]);
      expect(disposedBoxes, [box]);
      expect(boxCreator.value(), isNull);
    });
  });

  test('watch(this) on a node does not rebuild the instance', () {
    fakeAsync((async) {
      final node = ValueNotifierRef(0);
      final holderCreator = InstanceCreator<Holder>((ref) => Holder());
      final reader = Ref();

      final holder = holderCreator.watch(reader);
      holder.holdNode(node);
      expect(node.hasDependents, isTrue);

      node.value = 1;
      expect(holder.mounted, isTrue);
      expect(disposedHolders, isEmpty);

      reader.dispose();
      async.elapse(const Duration(seconds: 6));
      async.flushMicrotasks();

      expect(disposedHolders, [holder]);
      expect(node.hasDependents, isFalse);
    });
  });
}
