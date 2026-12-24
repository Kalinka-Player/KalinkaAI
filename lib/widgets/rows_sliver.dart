import 'dart:math' as math;

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// How tall a list's rows are, as last measured, shared by its slivers.
class RowExtent {
  double? value;
}

/// Where the slivers of a list had their rows, by the slivers' keys. Handed to
/// the list when it is built again, it opens where it was left without laying
/// out all there is above.
class RowPlaces {
  final _of = <Key?, _RowPlace>{};
}

/// How tall a sliver was when last laid out, the first row it then had, and
/// what that held for.
typedef _RowPlace = ({
  double total,
  int count,
  double width,
  int first,
  double offset,
});

/// A [ListView] of a [RowsSliver].
class RowsView extends ListView {
  final bool leaps;
  final RowPlaces? places;

  RowsView({
    super.key,
    required this.leaps,
    this.places,
    super.controller,
    super.physics,
    super.shrinkWrap,
    super.padding,
    required int super.itemCount,
    required super.itemBuilder,
  }) : super.builder();

  @override
  Widget buildChildLayout(BuildContext context) =>
      RowsSliver(delegate: childrenDelegate, leaps: leaps, places: places);
}

/// A [SliverList] for rows of much the same height that, where it [leaps],
/// goes straight to somewhere far off. The plain one builds and lays out every
/// row on the way, which over thousands of items takes seconds.
///
/// Given an [extent] it is one of many in its viewport, and holds no rows
/// while out of sight: it is as tall as it last was, or as its rows would be.
class RowsSliver extends SliverList {
  final bool leaps;
  final RowExtent? extent;

  /// Remembers where its rows are, past its own time.
  final RowPlaces? places;

  /// Measured again whenever its list is rebuilt. A [SliverList] whose count
  /// grows past the rows it has built keeps its old extent until it next
  /// scrolls, and so would misplace all that follows it.
  final bool remeasured;

  const RowsSliver({
    super.key,
    required super.delegate,
    required this.leaps,
    this.extent,
    this.places,
    this.remeasured = false,
  });

  @override
  RenderSliverList createRenderObject(BuildContext context) =>
      _RenderRows(childManager: context as SliverMultiBoxAdaptorElement)
        ..leaps = leaps
        ..extent = extent
        ..places = places
        ..id = key;

  @override
  void updateRenderObject(BuildContext context, RenderSliverList renderObject) {
    super.updateRenderObject(context, renderObject);
    (renderObject as _RenderRows)
      ..leaps = leaps
      ..extent = extent
      ..places = places
      ..id = key;
    if (remeasured) renderObject.markNeedsLayout();
  }
}

class _RenderRows extends RenderSliverList {
  _RenderRows({required super.childManager});

  /// Read only as it is laid out, and what is laid out does not depend on it.
  bool leaps = false;
  RowExtent? extent;
  RowPlaces? places;
  Key? id;

  /// Used where it was given no [places].
  final _own = RowPlaces();

  /// How it was last laid out, where that still holds.
  _RowPlace? get _was {
    final was = (places ?? _own)._of[id];
    return was != null &&
            was.count == childManager.childCount &&
            was.width == constraints.crossAxisExtent
        ? was
        : null;
  }

  void _keep(double total) {
    final first = firstChild;
    (places ?? _own)._of[id] = (
      total: total,
      count: childManager.childCount,
      width: constraints.crossAxisExtent,
      first: first == null ? 0 : indexOf(first),
      offset: first == null ? 0 : childScrollOffset(first)!,
    );
  }

  /// Starts laying out from the row it had first when last in sight, if that
  /// is just above where it is taken to now.
  bool _resume(_RowPlace? was, double target) {
    if (firstChild != null ||
        was == null ||
        was.first == 0 ||
        was.first >= was.count ||
        was.offset > target ||
        target - was.offset > constraints.viewportMainAxisExtent) {
      return false;
    }
    return addInitialChild(index: was.first, layoutOffset: was.offset);
  }

  @override
  void performLayout() {
    if (!leaps) return super.performLayout();
    final extent = this.extent;
    final target = constraints.scrollOffset + constraints.cacheOrigin;
    if (extent == null) {
      if (!_resume(_was, target)) _leap();
      super.performLayout();
      if (geometry!.scrollOffsetCorrection == null) {
        _keep(geometry!.scrollExtent);
      }
      return;
    }
    final count = childManager.childCount;
    double? taken;
    final was = _was;
    var each = extent.value ?? (was == null ? null : was.total / count);
    if (each == null &&
        firstChild == null &&
        (target > constraints.viewportMainAxisExtent ||
            constraints.remainingCacheExtent <= 0)) {
      each = _sample(count);
      // The only row of a section is no measure of the others'.
      if (count > 1) extent.value = each;
    }
    if (each != null) {
      final total = was?.total ?? each * count;
      if (constraints.remainingCacheExtent <= 0 || target >= total) {
        // Kept, so that what it is taken to be does not move what follows it.
        if (was == null || firstChild != null) _keep(total);
        childManager
          ..didStartLayout()
          ..setDidUnderflow(false);
        if (firstChild != null) collectGarbage(childCount, 0);
        geometry = SliverGeometry(scrollExtent: total, maxPaintExtent: total);
        childManager.didFinishLayout();
        return;
      }
      if (firstChild == null) {
        taken = total;
        final index = math.min((target * count / total).floor(), count - 1);
        if (!_resume(was, target) && index > 0) {
          addInitialChild(index: index, layoutOffset: index * total / count);
        }
      } else {
        _leap();
      }
    }
    super.performLayout();
    if (geometry!.scrollOffsetCorrection != null) return;
    _keep(geometry!.scrollExtent);
    _measure(extent);
    // Come upon from below, its last rows show how tall it is. What follows
    // is in sight, and stays where it was.
    final off = geometry!.scrollExtent - (taken ?? geometry!.scrollExtent);
    if (off.abs() > precisionErrorTolerance &&
        constraints.scrollOffset > 0 &&
        indexOf(lastChild!) == count - 1) {
      geometry = SliverGeometry(scrollOffsetCorrection: off);
    }
  }

  /// How tall one row is, for a list laid out anew far down. To lay out those
  /// above there instead is slow, and leaves one of them built, out of sight,
  /// for the list to load everything from.
  double? _sample(int count) {
    double? height;
    childManager.didStartLayout();
    if (addInitialChild(index: math.min(1, count - 1))) {
      final row = firstChild!;
      row.layout(constraints.asBoxConstraints(), parentUsesSize: true);
      height = paintExtentOf(row);
      collectGarbage(1, 0);
    }
    childManager.didFinishLayout();
    return height;
  }

  void _measure(RowExtent extent) {
    final last = lastChild;
    var row = firstChild;
    if (row == null || last == null) return;
    // The first has no gap above it.
    if (indexOf(row) == 0 && !identical(row, last)) row = childAfter(row);
    if (indexOf(row!) == 0 && extent.value != null) return;
    final height =
        childScrollOffset(last)! +
        paintExtentOf(last) -
        childScrollOffset(row)!;
    if (height > 0) extent.value = height / (indexOf(last) - indexOf(row) + 1);
  }

  /// Starts again from about the row the list was taken to, when that is
  /// screens away from those built. Where rows are is an estimate from then
  /// on, as how long the list is always was; [RenderSliverList] puts it right
  /// if it finds it wrong at the list's top.
  void _leap() {
    final first = firstChild, last = lastChild;
    if (first == null || last == null || !last.hasSize) return;
    final start = childScrollOffset(first), lastStart = childScrollOffset(last);
    if (start == null || lastStart == null) return;
    final end = lastStart + paintExtentOf(last);
    final firstIndex = indexOf(first), lastIndex = indexOf(last);
    final target = constraints.scrollOffset + constraints.cacheOrigin;
    final far = 2 * constraints.viewportMainAxisExtent;

    final int index;
    final double offset;
    if (target > end + far) {
      // The header, at the top, is no measure of a row.
      final row = firstIndex == 0 ? childAfter(first) : first;
      final rowStart = row == null ? null : childScrollOffset(row);
      if (rowStart == null || end <= rowStart) return;
      final extent = (end - rowStart) / (lastIndex - indexOf(row!) + 1);
      index = math.min(
        lastIndex + 1 + ((target - end) / extent).floor(),
        childManager.childCount - 1,
      );
      if (index <= lastIndex) return;
      offset = end + (index - lastIndex - 1) * extent;
    } else if (target + constraints.remainingCacheExtent < start - far) {
      index = target < far ? 0 : (firstIndex * target / start).floor();
      offset = index == 0 ? 0 : start * index / firstIndex;
    } else {
      return;
    }
    collectGarbage(childCount, 0);
    addInitialChild(index: index, layoutOffset: offset);
  }
}
