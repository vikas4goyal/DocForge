import 'package:doc_scanly/app/screens/home_refresh.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('a library change notifies Home with no route going away', () {
    final observer = HomeRefreshObserver();
    addTearDown(observer.dispose);
    var notifications = 0;
    observer.addListener(() => notifications++);

    observer.libraryChanged();

    expect(notifications, 1);
  });

  group('RefreshWhenShown', () {
    late HomeRefreshObserver observer;
    late int refreshes;

    setUp(() {
      observer = HomeRefreshObserver();
      refreshes = 0;
    });
    tearDown(() => observer.dispose());

    /// Two destinations kept alive side by side, as the tab shell keeps them.
    Future<void> show(WidgetTester tester, int index) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: IndexedStack(
          index: index,
          children: [
            const SizedBox(),
            RefreshWhenShown(
              observer: observer,
              onRefresh: () => refreshes++,
              child: const SizedBox(),
            ),
          ],
        ),
      ),
    );

    testWidgets('refreshes each time it comes into view', (tester) async {
      await show(tester, 0);
      expect(refreshes, 0);

      await show(tester, 1);
      expect(refreshes, 1);

      await show(tester, 0);
      expect(refreshes, 1);

      await show(tester, 1);
      expect(refreshes, 2);
    });

    testWidgets('does not refresh a screen in view from the start', (
      tester,
    ) async {
      await show(tester, 1);

      expect(refreshes, 0);
    });

    testWidgets('follows route changes only while in view', (tester) async {
      await show(tester, 0);
      observer.libraryChanged();
      expect(refreshes, 0);

      await show(tester, 1);
      observer.libraryChanged();
      expect(refreshes, 2);
    });
  });
}
