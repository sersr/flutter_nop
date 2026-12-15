import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

String getFirst(Ref ref) {
  secondProvider.watch(ref);
  return '1';
}

String getSecond(Ref ref) {
  thirdProvider.watch(ref);
  return '2';
}

String getThird(Ref ref) {
  firstProvider.watch(ref);
  return '3';
}

final firstProvider = InstanceCreator(getFirst);
final secondProvider = InstanceCreator(getSecond);
final thirdProvider = InstanceCreator(getThird);

void main() {
  test('provider circle test', () {
    final ref = Ref();
    CircularDependencyError? error;
    try {
      firstProvider.watch(ref);
    } catch (e) {
      if (e is CircularDependencyError) {
        error = e;
      }
    }
    void check() {
      expect(error != null, true);
      final list = error!.list;
      expect(list.length, 4);
      expect(list.first.name, list.last.name);
    }

    nopLog.w(error);
    check();
  });
}
