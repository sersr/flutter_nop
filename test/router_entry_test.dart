import 'package:flutter/widgets.dart';
import 'package:flutter_nop/router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

RouteQueueEntryPage _builder(RouteQueueEntry entry) {
  return MaterialIgnorePage(child: const SizedBox(), entry: entry);
}

NPageMain _buildRoot() {
  return NPageMain(
    pageBuilder: _builder,
    path: '/',
    pages: [
      NPage(
        path: 'a',
        pageBuilder: _builder,
        pages: [
          NPage(path: 'a1', pageBuilder: _builder),
          NPage(path: 'a2', pageBuilder: _builder),
        ],
      ),
      NPage(
        path: 'b',
        pageBuilder: _builder,
        pages: [NPage(path: 'b1', pageBuilder: _builder)],
      ),
      NPage(path: 'user/:name', pageBuilder: _builder),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('route indexes are unique across sibling subtrees', () {
    final root = _buildRoot();
    final all = <NPage>[];
    void walk(NPage page) {
      all.add(page);
      for (final child in page.pages) {
        walk(child);
      }
    }

    walk(root);

    expect(all.map((e) => e.index).toSet().length, all.length);
    for (final page in all) {
      expect(identical(root.getNPageFromIndex(page.index), page), true);
    }

    expect(root.depth, 0);
    expect(all.firstWhere((e) => e.path == 'a').depth, 1);
    expect(all.firstWhere((e) => e.path == 'a1').depth, 2);
    expect(all.firstWhere((e) => e.path == 'a2').depth, 2);
    expect(all.firstWhere((e) => e.path == 'b').depth, 1);
    expect(all.firstWhere((e) => e.path == 'b1').depth, 2);
    expect(all.firstWhere((e) => e.path == 'user/:name').depth, 1);
  });

  test('path params support encoded and non-word characters', () {
    final root = _buildRoot();
    const raw = '张三 a-b.c';
    final location = '/user/${Uri.encodeComponent(raw)}';
    final params = <String, dynamic>{};

    final page = root.getPageFromLocation(Uri.parse(location).path, params);

    expect(page, isNotNull);
    expect(page!.fullPath, '/user/:name');
    expect(params['name'], raw);

    final url = page.getUrl({'name': raw}, {'q': 'a&b c'});
    expect(
      url,
      '/user/${Uri.encodeComponent(raw)}'
      '?q=${Uri.encodeQueryComponent('a&b c')}',
    );

    final roundTrip = <String, dynamic>{};
    final parsedUrl = Uri.parse(url);
    expect(root.getPageFromLocation(parsedUrl.path, roundTrip), same(page));
    expect(roundTrip['name'], raw);
  });

  test('missing path param throws instead of producing null', () {
    final root = _buildRoot();
    final page = root.getPageFromLocation('/user/alice')!;
    expect(() => page.getUrl(const {}, const {}), throwsArgumentError);
  });

  test('error entries get unique page keys', () {
    final a = RouteQueueEntry.error(path: '/x');
    final b = RouteQueueEntry.error(path: '/x');
    expect(a.pageKey, isNot(b.pageKey));
  });

  test('popped future keeps the result after completion', () async {
    final root = _buildRoot();
    final page = root.getPageFromLocation('/a')!;
    final entry = RouteQueueEntry(
      nPage: page,
      params: const {},
      pageKey: const ValueKey('k'),
    );

    entry.remove('done');

    expect(entry.isCompleted, true);
    expect(await entry.popped, 'done');
  });

  test('router action cannot be reused', () {
    final root = _buildRoot();
    final router = NRouter(rootPage: root);
    final page = root.getPageFromLocation('/a')!;
    final action = RouterAction(page, router);

    action.go();

    expect(action.go, throwsStateError);
  });

  test('invalid restored index is rejected', () {
    final root = _buildRoot();
    final router = NRouter(rootPage: root);
    final restored = RouteQueue.fromJson({
      'list': [
        {
          'path': '/a',
          'params': <String, dynamic>{},
          'queryParams': <String, dynamic>{},
          'groupId': null,
          'index': 999,
          'id': 1,
          'pageKey': 'p+missing',
        },
      ],
    }, router.routerDelegate);

    expect(restored, isNull);
  });
}
