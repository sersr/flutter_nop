import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nop/nop.dart';

import '../../flutter_nop.dart';
import '../router/router.dart';

part 'notifier.dart';
part 'notify_scope.dart';
part 'provider.dart';
part 'provider_base.dart';
part 'provider_container.dart';
part 'provider_creator.dart';
part 'provider_error.dart';
part 'ref.dart';
part 'ref_node.dart';
part 'route_node.dart';
part 'value_notifier.dart';

/// Reactive state + dependency graph for Flutter, built on [ValueNotifier].
///
/// Three pieces work together:
///
/// * nodes — [ValueListenableRef] / [AList] / [AMap] / [NotifierRef] wrap a
///   value and hold the refs that read them. `.value` subscribes whoever is
///   reading right now, and `hold(ref)` / `watch(context)` name the reader when
///   the code runs outside a scope;
/// * scopes — [NotifyScope] (`.ns`) owns an element and a [ProviderRef] that is
///   pushed for the duration of the build, so a plain `.value` inside it
///   subscribes the element. A node recompute and a provider factory push their
///   own ref the same way: one stack of readers, never a zone;
/// * providers — [InstanceCreator] lazily builds and caches an object, records
///   the read edges of its factory, and disposes it once nothing reads it.
///
/// See `doc/change_notifier.md` for the full guide and examples.

typedef Ns = NotifyScope;

typedef AV<T> = ValueNotifierRef<T>;

typedef VNR<T> = ValueListenableRef<T>;
