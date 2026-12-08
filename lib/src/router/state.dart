part of 'router.dart';

extension GetTypeStateExt on State<StatefulWidget> {
  /// [group] shared group
  T get<T>(
    InstanceCreator<T> creator, {
    Object? group,
    bool useEntryGroup = true,
  }) {
    return context.get(creator, group: group, useEntryGroup: useEntryGroup);
  }

  Object? get groupId {
    return RouteQueueEntry.of(context)?.groupId;
  }
}

extension GetTypeExt on BuildContext {
  /// [group] shared group
  T get<T>(
    InstanceCreator<T> creator, {
    Object? group,
    bool useEntryGroup = true,
  }) {
    final router = NRouter.of(this);
    return router.getType<T>(
      creator,
      this,
      group: group,
      useEntryGroup: useEntryGroup,
    );
  }

  Object? get groupId {
    return RouteQueueEntry.of(this)?.groupId;
  }
}
