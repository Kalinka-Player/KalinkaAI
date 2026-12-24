import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import '../../data_model/browse_filters.dart';
import '../../data_model/data_model.dart';
import '../../data_model/search_results.dart';
import '../../providers/listing_presentation_provider.dart';
import '../browse_filters/filters_match_nothing.dart';
import '../browse_filters/presentation_toggle.dart';
import '../browse_rows_shimmer.dart';
import '../search_cards/artwork_grid.dart';
import '../search_cards/artwork_grid_card.dart';
import '../search_cards/browse_item_rows.dart';
import '../shelf_heading.dart';
import '../source_badge.dart';
import 'source_unavailable_row.dart';

/// What the selected sources found by name, as one ranked list. Narrow
/// overviews with inspired results show a short preview and View All.
///
/// Waits for every source before showing anything: the list is a merge, and
/// a merge that fills in as sources answer would reshuffle under the eye. A
/// source that failed is named below the rows instead of thinning them.
class NameMatchesBlock extends StatelessWidget {
  final SearchResults results;
  final NarrowedResults narrowed;
  final BrowseFilterQuery filter;

  final VoidCallback onViewAll;
  final ValueChanged<String> onRetry;
  final VoidCallback onReset;
  final ListingLayout? layout;
  final bool grid;

  /// Narrow overviews preview names only when inspired results follow.
  final bool preview;

  /// The gap above the heading, taken into the block so the Grid/List
  /// toggle can centre on the heading by reaching into it.
  final double reach;

  /// How many lead the block before View All.
  static const previewCount = 4;

  const NameMatchesBlock({
    super.key,
    required this.results,
    required this.narrowed,
    required this.filter,
    required this.onViewAll,
    required this.onRetry,
    required this.onReset,
    this.preview = true,
    this.reach = 0,
    this.layout,
    this.grid = false,
  });

  /// Whether the block has anything to say under [filter]: rows, rows still
  /// coming, or a source that could not answer. A kind with a presentation
  /// switch keeps the block, empty, unless [suggestionsShown]: beside
  /// suggestions, "nothing matches" would be untrue.
  static bool visible(
    SearchResults results,
    NarrowedResults narrowed,
    BrowseFilterQuery filter, {
    bool suggestionsShown = false,
  }) {
    if (filter.kind == ResultKind.recommendations) return false;
    return (ListingLayout.forSearch(filter.type) != null &&
            !suggestionsShown) ||
        !results.matchesSettled ||
        narrowed.matches.isNotEmpty ||
        _unavailable(results, filter).isNotEmpty;
  }

  static List<String> _unavailable(
    SearchResults results,
    BrowseFilterQuery filter,
  ) => [
    for (final source in results.unavailableMatchSources)
      if (filter.sources.isEmpty || filter.sources.contains(source)) source,
  ];

  @override
  Widget build(BuildContext context) {
    final settled = results.matchesSettled;
    final all = narrowed.matches;
    final expanded = filter.kind == ResultKind.nameMatches || !preview;
    final shown = expanded ? all : all.take(previewCount).toList();
    final unavailable = _unavailable(results, filter);
    final inset = grid ? ArtworkGridCard.inset : 0.0;

    // A sliver: opened in full it can hold hundreds of rows, and only those
    // in view are built.
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final heading = ShelfHeading(
                      title: 'NAME MATCHES',
                      count: settled && unavailable.isEmpty ? all.length : null,
                      onViewAll: settled && shown.length < all.length
                          ? onViewAll
                          : null,
                    );
                    final layout = this.layout;
                    if (layout == null) {
                      return Padding(
                        padding: EdgeInsets.only(top: reach),
                        child: heading,
                      );
                    }
                    return _HeadingWithToggle(
                      reach: reach,
                      heading: heading,
                      toggle: PresentationToggle(
                        layout: layout,
                        compact:
                            constraints.maxWidth <
                            600 *
                                MediaQuery.textScalerOf(context).scale(16) /
                                16,
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
        if (settled && shown.isEmpty && unavailable.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: inset, vertical: 28),
              child: FiltersMatchNothing(onReset: onReset),
            ),
          )
        else if (grid)
          SourceAttributionScope(
            source: null,
            child: SliverArtworkGrid(
              items: shown,
              loading: !settled,
              artists: filter.type == SearchType.artist,
            ),
          )
        else if (!settled)
          SliverToBoxAdapter(
            child: SourceAttributionScope(
              source: null,
              child: BrowseRowsShimmer.listing(
                count: previewCount,
                shape: ShimmerRowShape.forPreview(layout?.contentType),
                table: filter.type != null,
              ),
            ),
          )
        else
          SourceAttributionScope(
            source: null,
            child: SliverBrowseItemRows(items: shown),
          ),
        if (unavailable.isNotEmpty)
          SliverList.list(
            children: [
              for (final failed in unavailable)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: inset),
                  child: SourceUnavailableRow(
                    source: failed,
                    title: results.sources.titleOf(failed),
                    onRetry: () => onRetry(failed),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// The heading [reach] below the top, with the Grid/List toggle at the end
/// of its line, centred on it. The toggle takes from the gap above and the
/// space below only what a short heading leaves it.
class _HeadingWithToggle extends MultiChildRenderObjectWidget {
  final double reach;

  _HeadingWithToggle({
    required this.reach,
    required Widget heading,
    required Widget toggle,
  }) : super(children: [heading, toggle]);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHeadingWithToggle(reach, Directionality.of(context));

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHeadingWithToggle renderObject,
  ) {
    renderObject
      ..reach = reach
      ..textDirection = Directionality.of(context);
  }
}

class _HeadingParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderHeadingWithToggle extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _HeadingParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _HeadingParentData> {
  static const _gap = 12.0;

  _RenderHeadingWithToggle(this._reach, this._textDirection);

  double _reach;
  set reach(double value) {
    if (value == _reach) return;
    _reach = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _HeadingParentData) {
      child.parentData = _HeadingParentData();
    }
  }

  ({Size size, Offset heading, Offset toggle}) _arrange(
    BoxConstraints constraints, {
    required bool dry,
  }) {
    Size measure(RenderBox child, BoxConstraints childConstraints) {
      if (dry) return child.getDryLayout(childConstraints);
      child.layout(childConstraints, parentUsesSize: true);
      return child.size;
    }

    final width = constraints.maxWidth;
    final toggle = measure(lastChild!, constraints.loosen());
    final heading = measure(
      firstChild!,
      BoxConstraints.tightFor(width: math.max(0, width - toggle.width - _gap)),
    );
    // Above a heading shorter than the toggle with a smaller gap than it
    // needs, the toggle overhangs the top by that difference.
    final toggleTop = _reach + (heading.height - toggle.height) / 2;
    final ltr = _textDirection == TextDirection.ltr;
    return (
      size: constraints.constrain(
        Size(
          width,
          math.max(_reach + heading.height, toggleTop + toggle.height),
        ),
      ),
      heading: Offset(ltr ? 0 : width - heading.width, _reach),
      toggle: Offset(ltr ? width - toggle.width : 0, toggleTop),
    );
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _arrange(constraints, dry: true).size;

  @override
  void performLayout() {
    final arranged = _arrange(constraints, dry: false);
    size = arranged.size;
    (firstChild!.parentData! as _HeadingParentData).offset = arranged.heading;
    (lastChild!.parentData! as _HeadingParentData).offset = arranged.toggle;
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
