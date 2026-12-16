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
    held = creator.watchProvider(this);
  }

  @override
  void onDispose() => disposedHolders.add(this);
}

void main() {
  setUp(() {
    disposedBoxes.clear();
    disposedHolders.clear();
  });

  test('watchProvider(this) holds a provider for the instance lifetime', () {
    fakeAsync((async) {
      final boxCreator = InstanceCreator<Box>((ref) => Box());
      final holderCreator = InstanceCreator<Holder>((ref) => Holder());
      final reader = Ref();

      final holder = holderCreator.watchRef(reader);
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

}
