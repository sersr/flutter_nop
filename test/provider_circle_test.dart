import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

String getFirst(Ref ref) {
  secondProvider.watchRef(ref).value;
  return '1';
}

String getSecond(Ref ref) {
  thirdProvider.watchRef(ref).value;
  return '2';
}

String getThird(Ref ref) {
  firstProvider.watchRef(ref).value;
  return '3';
}

final firstProvider = InstanceCreator(getFirst);
final secondProvider = InstanceCreator(getSecond);
final thirdProvider = InstanceCreator(getThird);

void main() {
  test('provider circle test', () {
    final ref = Ref.weakRef();
    CircularDependencyError? error;
    try {
      firstProvider.watchRef(ref).value;
    } catch (e) {
      if (e is CircularDependencyError) {
        error = e;
      }
    }
    void check() {
      expect(error != null, true);
      final list = error!.list;
      expect(list.length, 4);
      expect(list.first.current, list.last.current);
    }

    nopLog.w(error);
    check();
  });
}
