import 'package:flutter_nop/src/change_notifier/notifier_scope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nop/nop.dart';

void main() {
  late InstanceCreator<String,Null> thirdProvider;
  final firstProvider = InstanceCreator((ref) {
    thirdProvider.get(ref);
    return '1';
  });

  final secondProvider = InstanceCreator((ref) {
    firstProvider.get(ref);
    return '2';
  });

  thirdProvider = InstanceCreator((ref) {
    secondProvider.get(ref);
    return '2';
  });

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
