import 'dart:ui';

import 'fit_aspect.dart';

/// How the watched streams over the row of everyone else share [bounds]:
/// [columns] to a row, each its picture's shape ([aspects], width over
/// height) as large as its cell allows, and the [height] the rows take.
///
/// The column count is the one that leaves the streams the most picture in
/// all. Stacked one over the other, two streams on a 5120×1440 screen were
/// each a fifth of its width; side by side they fill it. A tall window still
/// stacks them, since there that is the larger. An even split keeps the
/// fewer columns.
({int columns, List<Size> sizes, double height}) shareGrid({
  required List<double> aspects,
  required Size bounds,
  double gap = 8,
}) {
  ({int columns, List<Size> sizes, double height}) arrange(int columns) {
    final rows = (aspects.length / columns).ceil();
    final cell = Size(
      (bounds.width - gap * (columns - 1)) / columns,
      (bounds.height - gap * (rows - 1)) / rows,
    );
    final sizes = [for (final aspect in aspects) fitAspect(aspect, cell)];
    var height = gap * (rows - 1);
    for (var row = 0; row < rows; row++) {
      var tallest = 0.0;
      for (var i = row * columns; i < (row + 1) * columns; i++) {
        if (i < sizes.length && sizes[i].height > tallest) {
          tallest = sizes[i].height;
        }
      }
      height += tallest;
    }
    return (columns: columns, sizes: sizes, height: height);
  }

  double area(List<Size> sizes) =>
      sizes.fold(0, (sum, size) => sum + size.width * size.height);

  if (aspects.isEmpty) return (columns: 1, sizes: const [], height: 0);
  var best = arrange(1);
  for (var columns = 2; columns <= aspects.length; columns++) {
    final next = arrange(columns);
    if (area(next.sizes) > area(best.sizes)) best = next;
  }
  return best;
}
