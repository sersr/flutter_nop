import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

final class ParamBox extends ProviderParamsBase<(int, String)> {
  ParamBox(super.params);

  (int, String) get pair => params;
}

final class Box extends ProviderBase {
  Box(this.n);

  final int n;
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

  test('withoutRef：工厂不接 ref，也按 params 分槽', () {
    var runs = 0;
    final creator = InstanceCreatorParams<Box, int>.withoutRef((params) {
      runs++;
      return Box(params);
    });

    expect(creator.read(1).n, 1);
    expect(identical(creator.read(1), creator.read(1)), isTrue);
    expect(runs, 1);

    expect(creator.read(2).n, 2);
    expect(runs, 2);
  });

  test('withoutRef：InstanceCreator 不接 ref，读的是同一个对象', () {
    var runs = 0;
    final creator = InstanceCreator<Box, void>.withoutRef(() {
      runs++;
      return Box(runs);
    });

    final first = creator.read();
    expect(identical(creator.read(), first), isTrue);
    expect(runs, 1);
  });
}
