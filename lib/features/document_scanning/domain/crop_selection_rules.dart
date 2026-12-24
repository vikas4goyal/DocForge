/// What makes a crop selection something the correction can use.
///
/// The correction maps the selection's four corners onto the corners of the
/// output rectangle. That mapping exists for any four points, but only for a
/// plain four-sided outline is it the page the user meant: corners dragged
/// across one another describe a bow-tie, and a selection squeezed to a line
/// has no inside at all. Neither fails downstream — a bow-tie renders a folded
/// smear and a line renders a one-pixel image or, when the maths gives up, the
/// whole uncropped page — so they are refused here, before they become the
/// page.
library;

import 'package:doc_scanly/core/contracts/models/page.dart';

/// The rules a crop selection is held to.
abstract final class CropSelectionRules {
  /// How close to a page edge a coordinate is treated as being on it.
  ///
  /// Holding the selection still while the page turns rewrites its corners
  /// through two placements, which is exact on paper and off by a few parts in
  /// a trillion in floating point. A selection turned away and back again would
  /// then no longer *equal* the whole page, and the screen would offer to apply
  /// a change nobody made. A millionth of the page is far below one pixel of
  /// any capture, so nothing the user placed is moved by this.
  static const snapTolerance = 1e-6;

  /// The shortest side the handles will make, as a fraction of the page.
  ///
  /// Small enough never to be met by a deliberate crop, large enough that the
  /// output is still an image rather than a sliver.
  static const minimumSide = 0.02;

  /// The least "turn" the handles will leave at a corner.
  ///
  /// The cross product of the two sides meeting at a corner: zero when they lie
  /// along one line, growing as the corner opens. Holding every corner above
  /// this keeps the outline from collapsing even when each side is long enough.
  static const minimumCornerTurn = 1e-4;

  /// The shortest side anything may be applied with.
  ///
  /// Far below [minimumSide] on purpose. Turning the page re-fits it to the
  /// screen, which rescales a selection made at another angle; the gap means a
  /// selection the handles allowed is never then refused when it is applied.
  static const _collapsedSide = 1e-3;

  /// The least corner turn anything may be applied with.
  static const _collapsedCornerTurn = 1e-7;

  /// Returns [quad] with coordinates that are on a page edge, give or take
  /// rounding, placed exactly on it.
  static PageQuad snapToPageEdges(PageQuad quad) {
    NormalisedPoint snap(NormalisedPoint point) =>
        NormalisedPoint(x: _snap(point.x), y: _snap(point.y));

    return PageQuad(
      topLeft: snap(quad.topLeft),
      topRight: snap(quad.topRight),
      bottomRight: snap(quad.bottomRight),
      bottomLeft: snap(quad.bottomLeft),
    );
  }

  static double _snap(double value) {
    if (value.abs() <= snapTolerance) return 0;
    if ((value - 1).abs() <= snapTolerance) return 1;
    return value;
  }

  /// Whether [quad] is a plain four-sided outline that has not collapsed.
  ///
  /// The floor under everything: what may be applied at all. Says nothing about
  /// which way round the corners run — a mirrored selection runs the other way
  /// and is a perfectly good selection.
  static bool isWellFormed(PageQuad quad) =>
      _turnSign(
        quad,
        shortestSide: _collapsedSide,
        leastTurn: _collapsedCornerTurn,
      ) !=
      0;

  /// Whether the handles may leave the selection as [quad].
  ///
  /// Stricter than [isWellFormed] twice over: the sides must be a usable
  /// length, and the corners must run the way the screen shows them.
  ///
  /// [mirrored] is whether the page is currently shown mirrored (flipped one
  /// way but not both). On an unmirrored page the corners run clockwise from
  /// the top left; on a mirrored one, anticlockwise. A drag that turns the
  /// outline inside out reverses that, and would mirror the page without the
  /// user ever having asked for a flip.
  static bool isUsable(PageQuad quad, {required bool mirrored}) =>
      _turnSign(
        quad,
        shortestSide: minimumSide,
        leastTurn: minimumCornerTurn,
      ) ==
      (mirrored ? -1 : 1);

  /// +1 when every corner turns clockwise (with y running down the page), -1
  /// when every corner turns anticlockwise, 0 when the outline is not a plain
  /// quadrilateral of at least the given size.
  static int _turnSign(
    PageQuad quad, {
    required double shortestSide,
    required double leastTurn,
  }) {
    final corners = quad.corners;
    var sign = 0;

    for (var i = 0; i < 4; i++) {
      final a = corners[i];
      final b = corners[(i + 1) % 4];
      final c = corners[(i + 2) % 4];

      final abx = b.x - a.x;
      final aby = b.y - a.y;
      final bcx = c.x - b.x;
      final bcy = c.y - b.y;

      final lengthSquared = abx * abx + aby * aby;
      if (!lengthSquared.isFinite) return 0;
      if (lengthSquared < shortestSide * shortestSide) return 0;

      final turn = abx * bcy - aby * bcx;
      if (!turn.isFinite || turn.abs() < leastTurn) return 0;

      final direction = turn > 0 ? 1 : -1;
      // A corner turning against the others is a dent or a crossing: the
      // outline is no longer convex, so it is not a page.
      if (sign != 0 && direction != sign) return 0;
      sign = direction;
    }

    return sign;
  }
}
