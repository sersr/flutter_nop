import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

final class ParamBox extends ProviderParamsBase<(int, String)> {
  ParamBox(super.params);

  (int, String) get pair => params;
}

void main() {
  test('ProviderParamsBase 直接收到 params，不再需要 ref', () {
    final creator = InstanceCreatorParams<ParamBox, (int, String)>(
      (ref) => ParamBox(ref.params),
    );

    final box = creator.read((1, 'a'));
    expect(box.pair, (1, 'a'));
    expect(creator.read((2, 'b')).pair, (2, 'b'));
    expect(box.mounted, isTrue);
  });
}
