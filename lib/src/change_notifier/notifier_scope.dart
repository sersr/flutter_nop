import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nop/nop.dart';

import '../router/router.dart';
import '../../flutter_nop.dart';

part 'multi_notifier_ref.dart';
part 'notifier.dart';
part 'notify_scope.dart';
part 'page_scope.dart';
part 'provider_base.dart';
part 'provider_container.dart';
part 'ref.dart';
part 'ref_node.dart';
part 'value_notifier.dart';

/// Reactive state + dependency graph for Flutter, built on [ValueNotifier].
///
/// Three pieces work together:
///
/// * nodes — [ValueListenableRef] / [AList] / [AMap] / [NotifierRef] wrap a
///   value and hold the refs that read them. `.value` subscribes whoever is
///   reading right now, and `typed watch methods` name the reader when
///   the code runs outside a scope;
/// * scopes — [NotifyScope] (`.ns`) owns an element and a [Ref] that is
///   pushed for the duration of the build, so a plain `.value` inside it
///   subscribes the element. One stack of readers, never a zone;
/// * providers — [PageInstanceCreator] lazily builds and caches an object in a
///   [PageScope], which runs its lifecycle and disposes it with the scope.
///
/// See `doc/change_notifier.md` for the full guide and examples.

typedef Ns = NotifyScope;

typedef AV<T> = ValueNotifierRef<T>;

typedef VNR<T> = ValueListenableRef<T>;
