part of 'router.dart';

extension GetTypeStateExt on State<StatefulWidget> {
  /// [group] shared group
  ProviderHandle<T> get<T, P extends Object?>(
    InstanceCreator<T, P> creator, {
    Object? group,
    Object? key,
    bool useEntryGroup = true,
  }) {
    return context.get(
      creator,
      group: group,
      key: key,
      useEntryGroup: useEntryGroup,
    );
  }

  ProviderHandle<T> getParams<T, P extends Object>(
    InstanceCreatorParams<T, P> creator,
    P params, {
    Object? group,
    Object? key,
    bool useEntryGroup = true,
  }) {
    return context.getParams(
      creator,
      params,
      group: group,
      key: key,
      useEntryGroup: useEntryGroup,
    );
  }

  Object? get groupId {
    return RouteQueueEntry.of(context)?.groupId;
  }
}

extension GetTypeExt on BuildContext {
  /// [group] shared group
  ProviderHandle<T> get<T, P extends Object?>(
    InstanceCreator<T, P> creator, {
    Object? group,
    Object? key,
    bool useEntryGroup = true,
  }) {
    final container = ProviderContainerManager.of(this);

    if (container != null) {
      if (useEntryGroup) {
        group ??= NRouter.getGroup(this);
      }
      final ref = container.attach(this, creator);
      return creator.get(ref, key: key, group: group);
    }

    final router = NRouter.of(this);
    return router.get<T, P>(
      creator,
      this,
      group: group,
      key: key,
      useEntryGroup: useEntryGroup,
    );
  }

  ProviderHandle<T> getParams<T, P extends Object>(
    InstanceCreatorParams<T, P> creator,
    P params, {
    Object? group,
    Object? key,
    bool useEntryGroup = true,
  }) {
    final container = ProviderContainerManager.of(this);

    if (container != null) {
      if (useEntryGroup) {
        group ??= NRouter.getGroup(this);
      }
      final ref = container.attach(this, creator);
      return creator.get(ref, params, key: key, group: group);
    }

    final router = NRouter.of(this);
    return router.getParams<T, P>(
      creator,
      params,
      this,
      group: group,
      key: key,
      useEntryGroup: useEntryGroup,
    );
  }

  Object? get groupId {
    return RouteQueueEntry.of(this)?.groupId;
  }
}
