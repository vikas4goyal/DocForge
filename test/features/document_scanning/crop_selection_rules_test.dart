/// Tier 1 — what the crop screen will and will not accept as a selection.
///
/// The correction turns any four points into a page. These rules are what keep
/// it from being handed four points that are not one.
library;

import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/features/document_scanning/domain/crop_selection_rules.dart';
import 'package:flutter_test/flutter_test.dart';

PageQuad quad(List<(double, double)> points) => PageQuad(
  topLeft: NormalisedPoint(x: points[0].$1, y: points[0].$2),
  topRight: NormalisedPoint(x: points[1].$1, y: points[1].$2),
  bottomRight: NormalisedPoint(x: points[2].$1, y: points[2].$2),
  bottomLeft: NormalisedPoint(x: points[3].$1, y: points[3].$2),
);

PageQuad mirrored(PageQuad q) => PageQuad(
  topLeft: q.topRight,
  topRight: q.topLeft,
  bottomRight: q.bottomLeft,
  bottomLeft: q.bottomRight,
);

void main() {
  final skewed = quad([(0.1, 0.08), (0.9, 0.14), (0.87, 0.92), (0.12, 0.86)]);

  group('a usable selection', () {
    test('the whole page is one', () {
      expect(
        CropSelectionRules.isUsable(PageQuad.full, mirrored: false),
        isTrue,
      );
      expect(CropSelectionRules.isWellFormed(PageQuad.full), isTrue);
    });

    test('so is a document seen at an angle', () {
      expect(CropSelectionRules.isUsable(skewed, mirrored: false), isTrue);
    });

    test('so is one hanging over the edge of a turned page', () {
      // Turning the page leaves the selection where it was on screen, which can
      // put a corner outside the page. That is still an outline.
      final overhanging = quad([
        (-0.1, 0.05),
        (0.9, -0.12),
        (1.1, 0.9),
        (0.1, 1.08),
      ]);

      expect(CropSelectionRules.isUsable(overhanging, mirrored: false), isTrue);
    });
  });

  group('which way round the corners run', () {
    test('a mirrored page is selected the other way round', () {
      final flipped = mirrored(skewed);

      // A flip exchanges the names of the left and right corners, so on the
      // page they now run anticlockwise. That is the flip, not a fault.
      expect(CropSelectionRules.isUsable(flipped, mirrored: true), isTrue);
      expect(CropSelectionRules.isWellFormed(flipped), isTrue);
    });

    test('an outline turned inside out by a drag is refused', () {
      // The left edge pushed through the right one: every corner is where a
      // corner could be, but the page it describes is a mirror image the user
      // never asked for.
      final insideOut = quad([(0.9, 0.1), (0.6, 0.1), (0.6, 0.9), (0.9, 0.9)]);

      expect(CropSelectionRules.isUsable(insideOut, mirrored: false), isFalse);
    });

    test('and the same the other way on a mirrored page', () {
      expect(CropSelectionRules.isUsable(skewed, mirrored: true), isFalse);
    });
  });

  group('an outline that is not a page', () {
    test('corners dragged across one another make a bow-tie', () {
      final bowTie = quad([(0.1, 0.1), (0.9, 0.1), (0.1, 0.9), (0.9, 0.9)]);

      expect(CropSelectionRules.isUsable(bowTie, mirrored: false), isFalse);
      expect(CropSelectionRules.isUsable(bowTie, mirrored: true), isFalse);
      expect(CropSelectionRules.isWellFormed(bowTie), isFalse);
    });

    test('a corner pushed inside the others makes a dent', () {
      final dented = quad([(0.1, 0.1), (0.9, 0.1), (0.3, 0.3), (0.1, 0.9)]);

      expect(CropSelectionRules.isUsable(dented, mirrored: false), isFalse);
      expect(CropSelectionRules.isWellFormed(dented), isFalse);
    });

    test('a selection squeezed to a line has no inside', () {
      final line = quad([(0.5, 0.1), (0.5, 0.1), (0.5, 0.9), (0.5, 0.9)]);

      expect(CropSelectionRules.isUsable(line, mirrored: false), isFalse);
      expect(CropSelectionRules.isWellFormed(line), isFalse);
    });

    test('nor do four corners in one place', () {
      final point = quad([(0.4, 0.4), (0.4, 0.4), (0.4, 0.4), (0.4, 0.4)]);

      expect(CropSelectionRules.isWellFormed(point), isFalse);
    });

    test('three corners in a row are not four sides', () {
      final triangle = quad([(0.1, 0.1), (0.5, 0.1), (0.9, 0.1), (0.5, 0.9)]);

      expect(CropSelectionRules.isUsable(triangle, mirrored: false), isFalse);
    });
  });

  group('how small the handles will go', () {
    test('a sliver thinner than the minimum is refused by the handles', () {
      final sliver = quad([(0.4, 0.1), (0.41, 0.1), (0.41, 0.9), (0.4, 0.9)]);

      expect(CropSelectionRules.isUsable(sliver, mirrored: false), isFalse);
    });

    test(
      'but can still be applied, so a re-fitted selection never dead-ends',
      () {
        // Turning the page rescales a selection made at another angle. One the
        // handles allowed must not then be refused when it is applied.
        final sliver = quad([(0.4, 0.1), (0.41, 0.1), (0.41, 0.9), (0.4, 0.9)]);

        expect(CropSelectionRules.isWellFormed(sliver), isTrue);
      },
    );

    test('a selection just over the minimum is allowed', () {
      final small = quad([(0.4, 0.4), (0.43, 0.4), (0.43, 0.43), (0.4, 0.43)]);

      expect(CropSelectionRules.isUsable(small, mirrored: false), isTrue);
    });
  });

  group('snapping to the page edges', () {
    test('rounding error at an edge is removed', () {
      final nearlyFull = quad([
        (1e-13, -2e-14),
        (1 - 3e-13, 4e-15),
        (1 + 1e-12, 1 - 2e-13),
        (-5e-14, 1 + 6e-14),
      ]);

      expect(CropSelectionRules.snapToPageEdges(nearlyFull), PageQuad.full);
      expect(CropSelectionRules.snapToPageEdges(nearlyFull).isFullPage, isTrue);
    });

    test('anything the user placed is left where it is', () {
      expect(CropSelectionRules.snapToPageEdges(skewed), skewed);

      final nearTheEdge = quad([(0.001, 0), (0.999, 0), (1, 1), (0, 1)]);
      expect(CropSelectionRules.snapToPageEdges(nearTheEdge), nearTheEdge);
    });

    test('a corner the page has swung out from under stays outside', () {
      final overhanging = quad([(-0.1, 0), (1.2, 0), (1, 1), (0, 1)]);

      expect(CropSelectionRules.snapToPageEdges(overhanging), overhanging);
    });
  });
}
