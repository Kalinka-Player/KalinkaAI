import 'dart:math' as math;

/// The resting slots and the full, ordered range between them. Hit testing
/// uses this snapshot even while the glyphs move or another page arrives.
class AlphabetIndexLayout {
  AlphabetIndexLayout({
    required this.count,
    required this.height,
    required double slotHeight,
    required int active,
    required bool hasMore,
  }) : assert(count > 0 && active >= 0 && active < count) {
    more = hasMore && height >= slotHeight * 2 ? slotHeight : 0;
    final space = height - more;
    final capacity = math.max(3, (space / slotHeight).floor());
    final slots = math.min(count, capacity);
    step = math.min(slotHeight, space / slots);
    top = (space - step * slots) / 2;
    final sample = [
      for (var i = 0; i < slots; i++)
        slots == count ? i : (i * (count - 1) / (slots - 1)).round(),
    ];
    _insert(sample, active);
    indices = List.unmodifiable(sample);
  }

  final int count;
  final double height;
  late final double step;
  late final double top;
  late final double more;
  late final List<int> indices;
  double get bottom => top + step * indices.length;
  double center(int slot) => top + (slot + .5) * step;

  /// Keep both ends, substituting a nearby slot for a hidden group.
  /// Hover substitutions never feed back into the interpolation.
  void _insert(List<int> sample, int index, {int? keep}) {
    final after = sample.indexWhere((i) => i >= index);
    if (after <= 0 || sample[after] == index) return;
    final before = after - 1;
    final canReplaceBefore = before > 0 && sample[before] != keep;
    final canReplaceAfter = after < sample.length - 1 && sample[after] != keep;
    if (canReplaceBefore &&
        (!canReplaceAfter || index - sample[before] < sample[after] - index)) {
      sample[before] = index;
    } else if (canReplaceAfter) {
      sample[after] = index;
    } else if (sample.length >= 4) {
      // Between an endpoint and the current group, borrow the next
      // interior slot so all three and the opposite endpoint stay visible.
      sample.removeAt(before == 0 ? 2 : before - 1);
      sample.insert(before == 0 ? 1 : before, index);
    }
  }

  List<int> visible(int active, int? hover) {
    if (hover == null && indices.contains(active)) return indices;
    final shown = List.of(indices);
    _insert(shown, active);
    if (hover != null) _insert(shown, hover, keep: active);
    return shown;
  }

  int at(double y) {
    if (step <= 0 || y <= center(0)) return indices.first;
    final position = (y - center(0)) / step;
    final lower = position.floor();
    if (lower >= indices.length - 1) return indices.last;
    final a = indices[lower];
    final b = indices[lower + 1];
    return a + ((position - lower) * (b - a)).round();
  }

  double yFor(int index) {
    final slot = indices.indexWhere((i) => i >= index);
    if (slot < 0) return center(indices.length - 1);
    if (slot == 0) return center(0);
    final a = indices[slot - 1];
    return center(slot - 1) + step * (index - a) / (indices[slot] - a);
  }
}
