/// Tests for the bootstrap in `main.dart`: progress, failure and retry.
///
/// Composition is injected, so a start can be made to stall, fail or succeed on
/// demand — none of which the real one will do to order.
library;

import 'dart:async';

import 'package:doc_scanly/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The running application, as far as the bootstrap can tell.
Widget _application(String label) =>
    Directionality(textDirection: TextDirection.ltr, child: Text(label));

/// A composition the test finishes by hand, one attempt at a time.
class _Composition {
  final attempts = <Completer<Widget>>[];

  /// How the composed application asks to be composed again.
  Future<void> Function()? recompose;

  Future<Widget> call(Future<void> Function() recompose) {
    this.recompose = recompose;
    final attempt = Completer<Widget>();
    attempts.add(attempt);
    return attempt.future;
  }
}

void main() {
  const failed = "DocScanly couldn't finish starting.";
  const opening = 'Opening DocScanly…';

  testWidgets('shows progress, then the application', (tester) async {
    final composition = _Composition();
    await tester.pumpWidget(BootstrapApp(compose: composition.call));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text(opening), findsOneWidget);

    composition.attempts.single.complete(_application('library'));
    await tester.pump();
    await tester.pump();

    expect(find.text('library'), findsOneWidget);
    expect(find.text(opening), findsNothing);
  });

  testWidgets('a failed start offers a retry instead of a blank screen', (
    tester,
  ) async {
    final composition = _Composition();
    await tester.pumpWidget(BootstrapApp(compose: composition.call));

    composition.attempts.single.completeError(StateError('no database'));
    await tester.pump();
    await tester.pump();

    expect(find.text(failed), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('a retry shows progress while it runs', (tester) async {
    // The previous attempt's error stays in the snapshot until the new attempt
    // finishes. Shown as-is, tapping "Try again" changed nothing on screen, and
    // the natural response to that is to tap it again.
    final composition = _Composition();
    await tester.pumpWidget(BootstrapApp(compose: composition.call));
    composition.attempts.single.completeError(StateError('no database'));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('Try again'));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text(opening), findsOneWidget);
    expect(find.text(failed), findsNothing);
    expect(find.text('Try again'), findsNothing);

    composition.attempts.last.complete(_application('library'));
    await tester.pump();
    await tester.pump();

    expect(find.text('library'), findsOneWidget);
  });

  testWidgets('tapping retry twice starts one composition, not two', (
    tester,
  ) async {
    // Two at once would both open the database; the second to finish fails on
    // the first one's, and a start that worked is reported as one that did not.
    final composition = _Composition();
    await tester.pumpWidget(BootstrapApp(compose: composition.call));
    composition.attempts.single.completeError(StateError('no database'));
    await tester.pump();
    await tester.pump();

    // Both before the next frame, while the button is still on screen.
    await tester.tap(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await tester.pump();

    expect(composition.attempts, hasLength(2));

    composition.attempts.last.complete(_application('library'));
    await tester.pump();
    await tester.pump();

    expect(find.text('library'), findsOneWidget);
    expect(composition.attempts, hasLength(2));
  });

  testWidgets('a retry that fails again can be retried again', (tester) async {
    final composition = _Composition();
    await tester.pumpWidget(BootstrapApp(compose: composition.call));

    for (var attempt = 0; attempt < 3; attempt++) {
      composition.attempts.last.completeError(StateError('no database'));
      await tester.pump();
      await tester.pump();

      expect(find.text(failed), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(find.text(opening), findsOneWidget);
    }

    composition.attempts.last.complete(_application('library'));
    await tester.pump();
    await tester.pump();

    expect(composition.attempts, hasLength(4));
    expect(find.text('library'), findsOneWidget);
  });

  testWidgets('the running application can ask to be composed again', (
    tester,
  ) async {
    final composition = _Composition();
    await tester.pumpWidget(BootstrapApp(compose: composition.call));
    composition.attempts.single.complete(_application('device library'));
    await tester.pump();
    await tester.pump();

    await composition.recompose!();
    await tester.pump();
    expect(composition.attempts, hasLength(2));

    composition.attempts.last.complete(_application('iCloud library'));
    await tester.pump();
    await tester.pump();

    expect(find.text('iCloud library'), findsOneWidget);
    expect(find.text('device library'), findsNothing);
  });

  testWidgets('a request to compose again mid-composition is not run beside '
      'it, and is not lost', (tester) async {
    final composition = _Composition();
    await tester.pumpWidget(BootstrapApp(compose: composition.call));
    composition.attempts.single.complete(_application('device library'));
    await tester.pump();
    await tester.pump();

    // Asked three times while the second composition is still running.
    await composition.recompose!();
    await tester.pump();
    await composition.recompose!();
    await composition.recompose!();
    await tester.pump();

    expect(composition.attempts, hasLength(2));

    // It was asked for because something changed after the running one began,
    // so exactly one more follows — whatever the first one's fate.
    composition.attempts.last.complete(_application('stale'));
    await tester.pump();
    await tester.pump();

    expect(composition.attempts, hasLength(3));

    composition.attempts.last.complete(_application('current'));
    await tester.pump();
    await tester.pump();

    expect(find.text('current'), findsOneWidget);
    expect(composition.attempts, hasLength(3));
  });

  testWidgets('a request that lands between two compositions does not start '
      'a second one beside the first', (tester) async {
    // One composition has finished and the follow-up it owes is queued but
    // has not run yet. A request arriving in that gap starts a composition at
    // once; the queued follow-up then used to start another beside it.
    final composition = _Composition();
    await tester.pumpWidget(BootstrapApp(compose: composition.call));
    composition.attempts.single.complete(_application('device library'));
    await tester.pump();
    await tester.pump();

    await composition.recompose!();
    await tester.pump();
    await composition.recompose!();
    expect(composition.attempts, hasLength(2));

    // Registered after the bootstrap began waiting on this attempt, so it runs
    // straight after the bootstrap's own handling of the result: in the gap.
    final running = composition.attempts.last;
    unawaited(running.future.then((_) => composition.recompose!()));
    running.complete(_application('stale'));
    await tester.pump();
    await tester.pump();

    expect(
      composition.attempts,
      hasLength(3),
      reason: 'one composition runs at a time',
    );

    // What was asked for while the third was running still follows it.
    composition.attempts.last.complete(_application('also stale'));
    await tester.pump();
    await tester.pump();
    expect(composition.attempts, hasLength(4));

    composition.attempts.last.complete(_application('current'));
    await tester.pump();
    await tester.pump();

    expect(find.text('current'), findsOneWidget);
    expect(composition.attempts, hasLength(4));
  });

  testWidgets('nothing is started after the bootstrap has gone', (
    tester,
  ) async {
    final composition = _Composition();
    await tester.pumpWidget(BootstrapApp(compose: composition.call));
    composition.attempts.single.complete(_application('library'));
    await tester.pump();
    await tester.pump();
    final recompose = composition.recompose!;

    await tester.pumpWidget(const SizedBox.shrink());
    await recompose();
    await tester.pump();

    expect(composition.attempts, hasLength(1));
    expect(tester.takeException(), isNull);
  });
}
