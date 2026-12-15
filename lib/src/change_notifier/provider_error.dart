part of 'notifier_scope.dart';

/// Runs a creator factory inside the creation zone.
///
/// Shared by both slot kinds: the [CreationFrame] stack is what turns a
/// provider that asks for itself into [CircularDependencyError].
///
/// No read scope is pushed here. A factory is not a read: it creates objects
/// and runs their constructors, so anything read inside it — including reads
/// made by the objects being built — must not be recorded against the provider
/// on its behalf. The factory receives a ref and declares its edges with
/// `watch(ref)`.
T _runCreatorFactory<T, P>(
  CreatorMixin<T, P> creator,
  RefListenableMixin owner,
  ProviderRefParams<P> ref,
) {
  final stack =
      Zone.current[CreationFrame._key] as List<CreationFrame>? ??
      <CreationFrame>[];
  final current = CreationFrame(owner, StackTrace.current);

  if (stack.any((e) => identical(e.provider, owner))) {
    throw CircularDependencyError([...stack, current]);
  }

  stack.add(current);
  try {
    return runZoned(
      () => creator._factory(ref),
      zoneValues: {CreationFrame._key: stack},
    );
  } catch (e) {
    if (noplogEnabled) {
      nopLog.e(e);
    }
    rethrow;
  } finally {
    if (identical(stack.last, current)) stack.removeLast();
  }
}

/// One frame of the creation stack: which provider, and where it was asked for.
final class CreationFrame {
  new(this.provider, this._trace);

  static final _key = Object();

  /// Source location of a stack frame; handles VM's `package:x.dart:1:2`
  /// and web's `packages/x.dart 1:2`.
  static final _location = RegExp(
    r'(package:[^\s():]+|packages/[^\s():]+|file:///[^\s():]+|[^\s():]+\.dart)',
  );
  static final _lineCol = RegExp(r'^[:\s]+(\d+):(\d+)');
  static const _packagesPrefix = 'packages/';

  final Object provider;

  final StackTrace _trace;

  String get name => provider.toString();

  String? _position;
  String get position => _position ??= _parsePosition(_trace);

  @override
  String toString() {
    return '$name $position';
  }

  /// Walk down the stack, skipping frames from this package (flutter_nop),
  /// and return the first real external caller.
  static String _parsePosition(StackTrace trace) {
    if (!debugMode) return '';

    for (final frame in LineSplitter.split(trace.toString())) {
      if (frame.contains('(dart:')) continue;
      final match = _location.firstMatch(frame);
      if (match == null) continue; // e.g. <asynchronous suspension>

      var path = match.group(1)!;
      if (path.startsWith(_packagesPrefix)) {
        path = 'package:${path.substring(_packagesPrefix.length)}';
      }
      if (path.contains('package:flutter_nop/') ||
          path.contains('flutter_nop/lib/')) {
        continue;
      }

      final lineCol = _lineCol.firstMatch(frame.substring(match.end));
      return lineCol == null
          ? '($path)'
          : '($path:${lineCol.group(1)}:${lineCol.group(2)})';
    }
    return '';
  }
}

/// Thrown when a provider ends up asking for itself while it is being created.
///
/// [list] is the creation stack in order; the last entry is the provider that
/// was requested again.
class CircularDependencyError extends Error {
  new(this.list);
  final List<CreationFrame> list;

  @override
  String toString() {
    final buf = StringBuffer();
    final last = list.last;
    final it = list.iterator;
    while (it.moveNext()) {
      final item = it.current;
      if (item.name == last.name) {
        buf.write('* ');
      }

      buf.write(item);
      if (item != last) {
        buf.writeln();
      }
    }
    return '''
CircularDependencyError:
$buf
''';
  }
}

/// Thrown when a provider is accessed again before its creation has finished
/// (outside of a circular dependency).
class ProviderNotReadyError extends Error {
  new(this.instance, this.group);

  /// The instance that has not finished creating.
  final Object instance;

  /// The group the instance belongs to.
  final Object? group;

  @override
  String toString() {
    return '''
ProviderNotReadyError: provider is still being created and cannot be accessed again.
provider: $instance
group: ${group ?? 'null'}
Likely causes:
 - create obtains itself, directly or indirectly;
 - create is asynchronous and the provider is accessed before it completes.
''';
  }
}
