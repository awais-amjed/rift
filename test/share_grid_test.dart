import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/share_grid.dart';

void main() {
  const wide = 16 / 9;

  test('two streams on a super-wide screen sit side by side', () {
    // A 5120×1440 window, less the stage padding and the row under them.
    final grid = shareGrid(
      aspects: const [wide, wide],
      bounds: const Size(5096, 1300),
    );
    expect(grid.columns, 2);
    expect(grid.sizes.first.height, 1300);
    expect(grid.height, 1300);
  });

  test('two streams in a tall window stack', () {
    final grid = shareGrid(
      aspects: const [wide, wide],
      bounds: const Size(900, 1400),
    );
    expect(grid.columns, 1);
    expect(grid.sizes.first.width, 900);
    expect(grid.height, 900 / wide * 2 + 8);
  });

  test('one stream takes the whole room', () {
    final grid = shareGrid(
      aspects: const [wide],
      bounds: const Size(1600, 800),
    );
    expect(grid.columns, 1);
    expect(grid.sizes.single, const Size(1422.2222222222222, 800));
  });

  test('three streams on a wide screen go two to a row', () {
    final grid = shareGrid(
      aspects: const [wide, wide, wide],
      bounds: const Size(2400, 1300),
    );
    expect(grid.columns, 2);
    // Two rows, each as tall as its streams.
    expect(grid.height, closeTo(grid.sizes.first.height * 2 + 8, 0.001));
  });

  test('a split as good either way keeps the fewer columns', () {
    // Each stream is held by the width stacked and by the height side by
    // side, to the same size.
    final grid = shareGrid(aspects: const [1, 1], bounds: const Size(808, 808));
    expect(grid.columns, 1);
  });

  test('no streams take no room', () {
    final grid = shareGrid(aspects: const [], bounds: const Size(800, 600));
    expect(grid.sizes, isEmpty);
    expect(grid.height, 0);
  });
}
