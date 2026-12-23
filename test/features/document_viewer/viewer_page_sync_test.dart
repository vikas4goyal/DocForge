/// Tests the decision behind "jump to page": when the page surface has to be
/// moved, and when it must be left alone.
///
/// The surface itself is a plugin-backed widget that cannot run here, so it is
/// replaced by a stand-in that remembers where it is. What is pinned is the
/// part that was missing: the viewer's page number used to reach the surface
/// and be ignored.
library;

import 'package:doc_scanly/features/document_viewer/presentation/widgets/viewer_page_sync.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<int> jumps;

  /// Where the stand-in surface is, or null while it is not ready.
  int? shown;

  setUp(() {
    jumps = [];
    shown = 1;
  });

  Future<void> show(WidgetTester tester, int page) async {
    await tester.pumpWidget(
      ViewerPageSync(
        page: page,
        shownPage: () => shown,
        onJump: jumps.add,
        child: const SizedBox.shrink(),
      ),
    );
  }

  testWidgets('a typed page number moves the surface', (tester) async {
    await show(tester, 1);

    // The viewer asks for page 7; the surface is still on page 1.
    await show(tester, 7);

    expect(jumps, [7]);
  });

  testWidgets('a page reached by scrolling is left alone', (tester) async {
    await show(tester, 1);

    // The surface scrolled to page 2 and reported it, which is the only reason
    // the viewer's page changed. Jumping here would snap the page to its top
    // in the middle of the user's scroll.
    shown = 2;
    await show(tester, 2);

    expect(jumps, isEmpty);
  });

  testWidgets('opening a document does not jump anywhere', (tester) async {
    await show(tester, 1);

    expect(jumps, isEmpty);
  });

  testWidgets('a rebuild for any other reason does not jump', (tester) async {
    await show(tester, 3);
    shown = 1;

    // Same page, new frame: a favourite toggled, the theme changed.
    await show(tester, 3);

    expect(jumps, isEmpty);
  });

  testWidgets('the pages passed on the way to a jump do not restart it', (
    tester,
  ) async {
    await show(tester, 1);
    await show(tester, 5);

    // The surface is travelling to page 5 and reports each page it passes,
    // so the viewer's page briefly goes back to 2, 3 and 4.
    for (final passing in [2, 3, 4, 5]) {
      shown = passing;
      await show(tester, passing);
    }

    expect(jumps, [5]);
  });

  testWidgets('a request made before the surface is ready is passed on', (
    tester,
  ) async {
    // The surface decides what to do with it. Swallowing it here would lose
    // a jump made while a large document is still being laid out.
    shown = null;
    await show(tester, 1);

    await show(tester, 6);

    expect(jumps, [6]);
  });
}
