// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/playwright-core/src/server/dom.ts
// (_clickablePoint, quadMiddlePoint, findIntegerPointInsideQuad).
import 'dart:math' as math;

import 'core_screenshot.dart' show CoreRect;

/// One point of a quad, in CSS pixels.
typedef CorePoint = ({double x, double y});

/// Four corners of a (possibly transformed) box, clockwise from top-left.
typedef CoreQuad = List<CorePoint>;

/// Reads the quads of the protocols that send eight numbers per quad
/// (CDP and WebKit's `DOM.getContentQuads`).
List<CoreQuad> quadsFromFlatLists(Object? quads) => [
      for (final quad in quads as List? ?? const [])
        [
          for (var i = 0; i + 1 < (quad as List).length && i < 8; i += 2)
            (x: (quad[i] as num).toDouble(), y: (quad[i + 1] as num).toDouble())
        ]
    ];

/// The axis-aligned box around every quad, as upstream's `getBoundingBox`
/// for the engines that answer it from the content quads.
CoreRect? quadsBoundingRect(List<CoreQuad> quads) {
  var minX = double.infinity, minY = double.infinity;
  var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
  for (final quad in quads) {
    for (final point in quad) {
      minX = math.min(minX, point.x);
      maxX = math.max(maxX, point.x);
      minY = math.min(minY, point.y);
      maxY = math.max(maxY, point.y);
    }
  }
  if (minX == double.infinity) return null;
  return CoreRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY);
}

double _quadArea(CoreQuad quad) {
  // Sum of the directed areas of adjacent triangles.
  var area = 0.0;
  for (var i = 0; i < quad.length; ++i) {
    final p1 = quad[i];
    final p2 = quad[(i + 1) % quad.length];
    area += (p1.x * p2.y - p2.x * p1.y) / 2;
  }
  return area.abs();
}

CorePoint _quadMiddlePoint(CoreQuad quad) {
  var x = 0.0, y = 0.0;
  for (final point in quad) {
    x += point.x / 4;
    y += point.y / 4;
  }
  return (x: x, y: y);
}

double _triangleArea(CorePoint p1, CorePoint p2, CorePoint p3) =>
    (p1.x * (p2.y - p3.y) + p2.x * (p3.y - p1.y) + p3.x * (p1.y - p2.y)).abs() /
    2;

bool _isPointInsideQuad(CorePoint point, CoreQuad quad) {
  final area1 = _triangleArea(point, quad[0], quad[1]) +
      _triangleArea(point, quad[1], quad[2]) +
      _triangleArea(point, quad[2], quad[3]) +
      _triangleArea(point, quad[3], quad[0]);
  final area2 = _triangleArea(quad[0], quad[1], quad[2]) +
      _triangleArea(quad[1], quad[2], quad[3]);
  if ((area1 - area2).abs() > 0.1) return false;
  // Not on the right/bottom edge either: clicking there misses the element.
  return point.x < quad.map((p) => p.x).reduce(math.max) &&
      point.y < quad.map((p) => p.y).reduce(math.max);
}

CorePoint? _findIntegerPointInsideQuad(CoreQuad quad) {
  // Try all four rounding directions of the middle point.
  final middle = _quadMiddlePoint(quad);
  var x = middle.x.floorToDouble(), y = middle.y.floorToDouble();
  if (_isPointInsideQuad((x: x, y: y), quad)) return (x: x, y: y);
  x += 1;
  if (_isPointInsideQuad((x: x, y: y), quad)) return (x: x, y: y);
  y += 1;
  if (_isPointInsideQuad((x: x, y: y), quad)) return (x: x, y: y);
  x -= 1;
  if (_isPointInsideQuad((x: x, y: y), quad)) return (x: x, y: y);
  return null;
}

/// The point upstream's `_clickablePoint` picks from [quads]: each quad is
/// clipped to the top-level viewport, the ones with no area left are
/// dropped, and the middle of the first one wins. Firefox takes integer
/// coordinates, so there an integer point inside a quad is preferred.
///
/// Throws a [StateError] with upstream's message when nothing is left.
CorePoint clickablePointFromQuads(List<CoreQuad> quads,
    {required double viewportWidth,
    required double viewportHeight,
    bool integerPoint = false}) {
  if (quads.isEmpty) throw StateError('Element is not visible');
  final filtered = [
    for (final quad in quads)
      [
        for (final point in quad)
          (
            x: math.min(math.max(point.x, 0.0), viewportWidth),
            y: math.min(math.max(point.y, 0.0), viewportHeight),
          )
      ]
  ].where((quad) => quad.length == 4 && _quadArea(quad) > 0.99).toList();
  if (filtered.isEmpty) {
    throw StateError('Element is outside of the viewport');
  }
  if (integerPoint) {
    for (final quad in filtered) {
      final point = _findIntegerPointInsideQuad(quad);
      if (point != null) return point;
    }
  }
  return _quadMiddlePoint(filtered.first);
}
