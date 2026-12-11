/// Golden tests for the move destination picker.
///
/// Tagged `golden` and run on one canonical configuration in CI, as the other
/// library goldens are.
@Tags(['golden'])
library;

import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/features/document_library/domain/folder_move_rules.dart';
import 'package:doc_scanly/features/document_library/domain/move_destination.dart';
import 'package:doc_scanly/features/document_library/presentation/library_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/widgets/library_move_destination_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _phone = Size(390, 844);
const _tablet = Size(1024, 1366);

const _destinations = [
  MoveDestination(folders: []),
  MoveDestination(folders: ['Invoices']),
  MoveDestination(folders: ['Invoices', '2026']),
  MoveDestination(folders: ['Receipts'], refusal: FolderMoveRefusal.nameTaken),
  MoveDestination(folders: ['Tax'], refusal: FolderMoveRefusal.intoItself),
  MoveDestination(
    folders: ['Tax', 'Quarter 3'],
    refusal: FolderMoveRefusal.intoItself,
  ),
];

void main() {
  for (final (name, size, brightness) in [
    ('phone_light', _phone, Brightness.light),
    ('phone_dark', _phone, Brightness.dark),
    ('tablet_light', _tablet, Brightness.light),
    ('tablet_dark', _tablet, Brightness.dark),
  ]) {
    testWidgets('move destination sheet, $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: brightness == Brightness.dark ? AppTheme.dark : AppTheme.light,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showMoveDestinationSheet(
                    context,
                    title: 'Move Tax',
                    load: () async => const Result.success(_destinations),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      // A chosen row shows the selected state and the enabled confirm label.
      await tester.tap(find.byKey(LibraryKeys.moveDestination('Invoices')));
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('move_destination_sheet_$name.png'),
      );
    });
  }
}
