import 'package:flutter_nop/src/change_notifier/notifier_scope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nop/nop.dart';

String getFirst(Ref ref) {
  secondProvider.get(ref);
  return '1';
}

String getSecond(Ref ref) {
  thirdProvider.get(ref);
  return '2';
}

String getThird(Ref ref) {
  firstProvider.get(ref);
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
      firstProvider.get(ref);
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

    Log.w(error);
    check();
  });
}
