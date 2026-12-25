import 'package:duckpanel/duckpanel.dart';
// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
// Keep Material controls available without a separate UI dependency.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Excludes [child] and its subtree from rage click detection.
class DuckpanelNoFrustration extends StatelessWidget {
  const DuckpanelNoFrustration({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

void listenForClicks(DuckpanelClient client) {
  final router = GestureBinding.instance.pointerRouter;
  final active = <int>{};
  PointerDownEvent? down;
  double distance = 0;

  void route(PointerEvent event) {
    if (event is PointerDownEvent) {
      active.add(event.pointer);
      down = active.length == 1 ? event : null;
      distance = 0;
      return;
    }
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      active.remove(event.pointer);
    }
    final start = down;
    if (start == null || start.pointer != event.pointer) return;
    if (event is PointerMoveEvent) distance += event.delta.distance;
    if (event is PointerCancelEvent || distance >= kTouchSlop) {
      down = null;
    } else if (event is PointerUpEvent) {
      down = null;
      _click(client, start);
    }
  }

  router.addGlobalRoute(route);
  client.addCloseListener(() => router.removeGlobalRoute(route));
}

final _plainKey = RegExp(r'^[A-Za-z][A-Za-z_-]{0,39}$');

void _click(DuckpanelClient client, PointerDownEvent down) {
  final binding = WidgetsBinding.instance;
  final view = binding.platformDispatcher.view(id: down.viewId);
  if (view == null) return;
  final result = HitTestResult();
  binding.hitTestInView(result, down.position, down.viewId);
  // Some containers forward hits without adding themselves to the result.
  final hits = <RenderObject>{};
  for (final entry in result.path) {
    final target = entry.target;
    if (target is RenderObject) {
      RenderObject? node = target;
      while (node != null && hits.add(node)) {
        node = node.parent;
      }
    }
  }
  final chain = <Widget>[];
  void visit(Element element) {
    final render = element.renderObject;
    if (render != null && !hits.contains(render)) return;
    if (render != null) chain.add(element.widget);
    element.visitChildren(visit);
  }

  binding.rootElement?.visitChildren(visit);
  if (chain.isEmpty ||
      chain.any((w) => w is EditableText || w is DuckpanelNoFrustration)) {
    return;
  }

  // Controls build their own InkWell and GestureDetector. Resume looking
  // for deeper controls when we reach the caller-supplied content.
  Widget widget = chain.last;
  Widget? control;
  for (final w in chain) {
    if (control != null) {
      final content = switch (control) {
        ButtonStyleButton b => b.child == w,
        IconButton b => b.icon == w || b.selectedIcon == w,
        FloatingActionButton b => b.child == w,
        ListTile t =>
          t.title == w || t.subtitle == w || t.leading == w || t.trailing == w,
        CupertinoButton b => b.child == w,
        InkWell i => i.child == w,
        _ => false,
      };
      if (content) control = null;
    }
    if (control == null &&
        (w is ButtonStyleButton ||
            w is IconButton ||
            w is FloatingActionButton ||
            w is ListTile ||
            w is CupertinoButton ||
            w is InkWell)) {
      control = widget = w;
    } else if (w.key is ValueKey<String> ||
        (control == null && w is GestureDetector)) {
      widget = w;
    }
  }
  final key = widget.key;
  final suffix = key is ValueKey<String> && _plainKey.hasMatch(key.value)
      ? '#${key.value}'
      : '';
  final size = view.physicalSize / view.devicePixelRatio;
  client.recordClick(
    x: down.position.dx,
    y: down.position.dy,
    width: size.width,
    height: size.height,
    target: '${widget.runtimeType}$suffix',
  );
}
