import 'package:flutter_nop/flutter_nop.dart';

import 'app_log.dart';

class PageCounter extends ProviderBase {
  static int _seq = 0;
  static final provider = PageInstanceCreator<PageCounter>(PageCounter.new);

  final int id = ++_seq;
  final count = 0.val;

  @override
  void onInit() {
    AppLog.add(LogKind.provider, 'PageCounter#$id onInit (page scope)');
  }

  @override
  void onDispose() {
    AppLog.add(LogKind.provider, 'PageCounter#$id onDispose');
  }

  void increment() {
    count.value++;
    AppLog.add(LogKind.state, 'PageCounter#$id count=${count.value}');
  }
}

class SharedCounter extends ProviderBase {
  static int _seq = 0;
  static final provider = PageInstanceCreator<SharedCounter>.shared(
    SharedCounter.new,
  );

  final int id = ++_seq;
  final count = 0.val;

  @override
  void onInit() {
    AppLog.add(
      LogKind.provider,
      'SharedCounter#$id onInit (shared by route group)',
    );
  }

  @override
  void onDispose() {
    AppLog.add(
      LogKind.provider,
      'SharedCounter#$id onDispose (last lease released)',
    );
  }

  void increment() {
    count.value++;
    AppLog.add(LogKind.state, 'SharedCounter#$id count=${count.value}');
  }
}

class ItemController extends ProviderParamsBase<String> {
  static int _seq = 0;
  static final provider = PageInstanceCreatorParams<ItemController, String>(
    ItemController.new,
  );

  ItemController(super.params);

  final int id = ++_seq;
  final count = 0.val;

  @override
  void onInit() {
    AppLog.add(LogKind.provider, 'ItemController#$id(params=$params) onInit');
  }

  @override
  void onDispose() {
    AppLog.add(
      LogKind.provider,
      'ItemController#$id(params=$params) onDispose',
    );
  }

  void increment() {
    count.value++;
    AppLog.add(
      LogKind.state,
      'ItemController#$id(params=$params) count=${count.value}',
    );
  }
}

class VisitCounter extends ProviderBase {
  static int _seq = 0;
  static final provider = PageInstanceCreator<VisitCounter>.shared(
    VisitCounter.new,
  );

  final int id = ++_seq;
  final count = 0.val;

  @override
  void onInit() {
    AppLog.add(
      LogKind.provider,
      'VisitCounter#$id onInit (read via watchProvider)',
    );
  }

  @override
  void onDispose() {
    AppLog.add(LogKind.provider, 'VisitCounter#$id onDispose');
  }

  void increment() {
    count.value++;
    AppLog.add(LogKind.state, 'VisitCounter#$id count=${count.value}');
  }
}

class ProfileController extends ProviderBase {
  static int _seq = 0;
  static final provider = PageInstanceCreator<ProfileController>(
    ProfileController.new,
  );

  final int id = ++_seq;
  late final VisitCounter visits;

  @override
  void onInit() {
    visits = VisitCounter.provider.watchProvider(this);
    AppLog.add(LogKind.provider, 'ProfileController#$id onInit');
  }

  @override
  void onDispose() {
    AppLog.add(LogKind.provider, 'ProfileController#$id onDispose');
  }
}
