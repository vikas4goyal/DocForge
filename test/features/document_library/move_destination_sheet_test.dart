import 'dart:async';

import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/features/document_library/domain/folder_move_rules.dart';
import 'package:doc_scanly/features/document_library/domain/move_destination.dart';
import 'package:doc_scanly/features/document_library/presentation/library_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/widgets/library_move_destination_sheet.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _destinations = [
  MoveDestination(folders: []),
  MoveDestination(folders: ['Archive']),
  MoveDestination(folders: ['Tax'], refusal: FolderMoveRefusal.intoItself),
  MoveDestination(
    folders: ['Tax', '2026'],
    refusal: FolderMoveRefusal.intoItself,
  ),
];

void main() {
  Future<void> open(WidgetTester tester, MoveDestinationLoader load) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                await showMoveDestinationSheet(
                  context,
                  title: 'Move Tax',
                  load: load,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows a loader until destinations arrive', (tester) async {
    final pending = Completer<Result<List<MoveDestination>>>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryMoveDestinationSheet(
            title: 'Move',
            load: () => pending.future,
          ),
        ),
      ),
    );

    expect(find.byKey(LibraryKeys.moveDestinationLoading), findsOneWidget);
    pending.complete(const Result.success(_destinations));
    await tester.pumpAndSettle();
    expect(find.byKey(LibraryKeys.moveDestinationLoading), findsNothing);
    expect(find.byKey(LibraryKeys.moveDestinationRoot), findsOneWidget);
  });

  testWidgets('confirm stays disabled until an eligible row is chosen', (
    tester,
  ) async {
    await open(tester, () async => const Result.success(_destinations));

    FilledButton confirm() => tester.widget<FilledButton>(
      find.byKey(LibraryKeys.moveDestinationConfirm),
    );
    expect(confirm().onPressed, isNull);

    await tester.tap(find.byKey(LibraryKeys.moveDestination('Tax')));
    await tester.pump();
    expect(confirm().onPressed, isNull);
    expect(find.text('Cannot move a folder into itself'), findsNWidgets(2));

    await tester.tap(find.byKey(LibraryKeys.moveDestination('Archive')));
    await tester.pump();
    expect(confirm().onPressed, isNotNull);
    expect(find.text('Move to Archive'), findsOneWidget);
  });

  testWidgets('a screen reader can choose an eligible row, not a refused one', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await open(tester, () async => const Result.success(_destinations));

    FilledButton confirm() => tester.widget<FilledButton>(
      find.byKey(LibraryKeys.moveDestinationConfirm),
    );
    SemanticsNode row(String path) =>
        tester.getSemantics(find.byKey(LibraryKeys.moveDestination(path)));

    expect(
      row('Archive').getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
    );
    expect(
      row('Tax').getSemanticsData().hasAction(SemanticsAction.tap),
      isFalse,
    );

    tester.semantics.tap(find.semantics.byLabel(RegExp('Archive')));
    await tester.pump();
    expect(confirm().onPressed, isNotNull);
    semantics.dispose();
  });

  testWidgets('returns the chosen folder segments', (tester) async {
    List<String>? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => chosen = await showMoveDestinationSheet(
                context,
                title: 'Move',
                load: () async => const Result.success(_destinations),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(LibraryKeys.moveDestinationRoot));
    await tester.pump();
    await tester.tap(find.byKey(LibraryKeys.moveDestinationConfirm));
    await tester.pumpAndSettle();

    expect(chosen, isEmpty);
    expect(find.byKey(LibraryKeys.moveDestinationSheet), findsNothing);
  });

  testWidgets('a listing failure offers a retry that lists again', (
    tester,
  ) async {
    var calls = 0;
    await open(tester, () async {
      calls++;
      return calls == 1
          ? const Result.failure(Failure.storage())
          : const Result.success(_destinations);
    });

    expect(find.byKey(LibraryKeys.moveDestinationRetry), findsOneWidget);
    await tester.tap(find.byKey(LibraryKeys.moveDestinationRetry));
    await tester.pumpAndSettle();

    expect(calls, 2);
    expect(find.byKey(LibraryKeys.moveDestination('Archive')), findsOneWidget);
  });

  testWidgets('with no folders, explains how to create one', (tester) async {
    await open(
      tester,
      () async => const Result.success([MoveDestination(folders: [])]),
    );

    expect(find.textContaining('No folders yet'), findsOneWidget);
  });

  testWidgets('announces destinations by full path and reason', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, () async => const Result.success(_destinations));

    expect(find.bySemanticsLabel('Move to Root'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'Move to Tax/2026, Cannot move a folder into itself',
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('rows meet the 48dp target and survive large text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, () async => const Result.success(_destinations));

    final row = tester.getSize(
      find.byKey(LibraryKeys.moveDestination('Archive')),
    );
    expect(row.height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });
}
