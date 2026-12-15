import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_nop/flutter_nop.dart';
import 'package:flutter_test/flutter_test.dart';

/// GC 是唯一没有 API 可以主动触发的路径，所以这里用分配压力把 VM 推到回收，
/// 再观察 `WeakReference` / `hasDependents` 是否真的变了。
///
/// 这组用例只在 VM 上跑：web 的 `FinalizationRegistry` 不保证执行。
Future<bool> gcUntil(bool Function() done, {int rounds = 300}) async {
  for (var i = 0; i < rounds; i++) {
    if (done()) return true;
    // 4MB 垃圾，撑起旧生代，逼出一次 full GC
    final garbage = List<int>.filled(1 << 19, i);
    garbage[0] = i; // 引用一下，确保分配不会被优化掉
    await Future<void>.delayed(Duration.zero);
  }
  return done();
}

/// 一个读到 [source] 的读者，返回后它就没有任何强引用了。
void readOnce(ValueNotifierRef<int> source) {
  final reader = Ref.weakRef();
  source.watch(reader);
}

/// 一个必然失败的 [NotifierRefAsync]，返回时重试定时器已经 armed。
/// 重试周期取得很短，好让回收进行的这段时间里定时器真的会响。
NotifierRefAsync<int> failingOnce() {
  final node = NotifierRefAsync<int>(
    (ref) async => throw StateError('boom'),
    retryDuration: const Duration(milliseconds: 100),
  );
  node.valueAsync.ignore();
  return node;
}

void main() {
  test('读者被回收后，上游自动摘掉依赖条目', () async {
    final source = ValueNotifierRef(0);
    readOnce(source);
    expect(source.hasDependents, isTrue);

    expect(
      await gcUntil(() => !source.hasDependents),
      isTrue,
      reason: 'Finalizer 没有在分配压力下触发，说明弱依赖条目没有被清理',
    );
  }, skip: kIsWeb);

  test('读者还活着时，依赖条目不会提前消失', () async {
    final source = ValueNotifierRef(0);
    final reader = Ref.weakRef();
    source.watch(reader);
    expect(source.hasDependents, isTrue);

    await gcUntil(() => !source.hasDependents, rounds: 60);
    expect(source.hasDependents, isTrue, reason: '读者被强引用，条目必须保留');

    reader.dispose();
    expect(source.hasDependents, isFalse);
  }, skip: kIsWeb);

  test('持续失败的 NotifierRefAsync 不被重试定时器钉住', () async {
    final node = WeakReference(failingOnce());

    expect(
      await gcUntil(() => node.target == null),
      isTrue,
      reason: '重试定时器仍强持有节点：Timer 回调必须只捕获 WeakReference',
    );

    // 定时器到点后只会拿不到 target，安静地结束。
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }, skip: kIsWeb);
}
