import 'package:flutter_nop/src/change_notifier/notifier_scope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nop/nop.dart';

void main() {
  late InstanceCreator thirdProvider;
  final firstProvider = InstanceCreator((owner) {
    thirdProvider.get(owner);
    return '1';
  });

  final secondProvider = InstanceCreator((owner) {
    firstProvider.get(owner);
    return '2';
  });

  thirdProvider = InstanceCreator((owner) {
    secondProvider.get(owner);
    return '2';
  });

  test('provider circle test', () {
    final owner = ProviderOwner(() {});
    CircularDependencyError? error;
    try {
      firstProvider.get(owner);
    } catch (e) {
      Log.w(e);
      if (e is CircularDependencyError) {
        error = e;
      }
    }
    expect(error != null, true);
    final list = error!.list;
    expect(list.length, 4);
    expect(list.first.current, list.last.current);
  });
}
