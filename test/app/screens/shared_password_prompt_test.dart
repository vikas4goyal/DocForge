/// Tests the password prompt a protected PDF gets when it is shared into the
/// app from another application.
///
/// A share has no import sheet for the question to appear in, so it is asked
/// in a sheet of its own. Before that sheet existed the import stopped at the
/// protected file and showed nothing at all.
library;

import 'dart:async';
import 'dart:io';

import 'package:doc_scanly/app/screens/shell_screens.dart';
import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/isolates/background_worker.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_import/application/usecases/import_usecases.dart';
import 'package:doc_scanly/features/document_import/domain/import_rules.dart';
import 'package:doc_scanly/features/document_import/infrastructure/repositories/fake_import_sources.dart';
import 'package:doc_scanly/features/document_import/presentation/cubit/import_cubit.dart';
import 'package:doc_scanly/features/document_import/presentation/cubit/import_state.dart';
import 'package:doc_scanly/features/document_import/presentation/import_keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// An import whose answers are scripted, so no file is ever touched.
///
/// What is under test is the conversation between the prompt and the import:
/// when the sheet opens, when it closes, and what a dismissal means. Whether a
/// password really opens a PDF is the Cubit test's business.
class _ScriptedImport extends ImportCubit {
  _ScriptedImport({this.protectedFiles = 1})
    : super(
        FakeGalleryPicker(),
        FakeFileBrowser(),
        ImportFiles(
          ImportImages(
            const InlineBackgroundWorker(),
            _neverStaged,
            SequentialIdGenerator(),
            _neverCopied,
          ),
          ImportPdf(
            FakePdfInspector(),
            _NeverWrites(),
            (id) => '/never/${id.value}.pdf',
            InMemoryPublicFileStore(),
            FixedClock(DateTime.utc(2026)),
            SequentialIdGenerator(),
          ),
        ),
      );

  /// How many protected files the share still has to ask about.
  int protectedFiles;

  final List<String> calls = [];

  /// Holds the import open after an answer until completed, when set.
  ///
  /// A real import takes long enough for a second share to arrive and ask a
  /// question of its own while this one is still running.
  Completer<void>? importGate;

  static const _shared = ImportState.initial();

  /// Puts the import where a share leaves it: stopped at a protected file.
  void stopAtProtectedFile() => emit(_asking());

  ImportState _asking() => _shared.copyWith(
    status: ImportStatus.awaitingPassword,
    source: ImportSource.shareSheet,
    protectedFilePath: '/inbox/locked-$protectedFiles.pdf',
  );

  Future<void> _carryOn() async {
    emit(
      _shared.copyWith(
        status: ImportStatus.importing,
        source: ImportSource.shareSheet,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    if (importGate case final gate?) await gate.future;

    protectedFiles--;
    emit(
      protectedFiles > 0
          ? _asking()
          : _shared.copyWith(
              status: ImportStatus.done,
              source: ImportSource.shareSheet,
            ),
    );
  }

  @override
  Future<void> submitPassword(String password) {
    calls.add('password:$password');
    return _carryOn();
  }

  @override
  Future<void> cancelPassword() {
    calls.add('cancelPassword');
    return _carryOn();
  }
}

void main() {
  late BuildContext home;

  Future<_ScriptedImport> pumpHome(
    WidgetTester tester, {
    int protectedFiles = 1,
  }) async {
    final cubit = _ScriptedImport(protectedFiles: protectedFiles);
    addTearDown(cubit.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) {
              home = context;
              return const Text('Home');
            },
          ),
        ),
      ),
    );

    return cubit;
  }

  /// Enters [password] into the prompt and submits it.
  Future<void> answer(WidgetTester tester, String password) async {
    await tester.enterText(find.byKey(ImportKeys.passwordField), password);
    await tester.tap(find.byKey(ImportKeys.passwordSubmitButton));
    // A bounded number of frames: a progress indicator is on screen while the
    // import carries on, and it never settles.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('a protected PDF shared into the app is asked about', (
    tester,
  ) async {
    final cubit = await pumpHome(tester);
    cubit.stopAtProtectedFile();

    var finished = false;
    final asking = askForSharedPasswords(
      home,
      cubit,
    ).then((_) => finished = true);
    await tester.pumpAndSettle();

    // The regression: nothing appeared here at all.
    expect(find.byKey(ImportKeys.passwordField), findsOneWidget);
    expect(finished, isFalse);

    await answer(tester, 'hunter2');
    await tester.pumpAndSettle();
    await asking;

    expect(cubit.calls, ['password:hunter2']);
    expect(cubit.state.status, ImportStatus.done);
    expect(find.byKey(ImportKeys.passwordField), findsNothing);
    expect(finished, isTrue);
  });

  testWidgets('each protected file in the share is asked about in turn', (
    tester,
  ) async {
    final cubit = await pumpHome(tester, protectedFiles: 2);
    cubit.stopAtProtectedFile();

    final asking = askForSharedPasswords(home, cubit);
    await tester.pumpAndSettle();

    await answer(tester, 'first');
    await tester.pumpAndSettle();

    // Still asking, about the next file, and not finished early.
    expect(find.byKey(ImportKeys.passwordField), findsOneWidget);
    expect(cubit.state.status, ImportStatus.awaitingPassword);

    await answer(tester, 'second');
    await tester.pumpAndSettle();
    await asking;

    expect(cubit.calls, ['password:first', 'password:second']);
    expect(find.byKey(ImportKeys.passwordField), findsNothing);
  });

  testWidgets('dismissing the prompt declines the file', (tester) async {
    final cubit = await pumpHome(tester);
    cubit.stopAtProtectedFile();

    final asking = askForSharedPasswords(home, cubit);
    await tester.pumpAndSettle();

    // A tap outside the sheet. Left unanswered, the import would stay stopped
    // at this file for good, holding on to everything shared with it.
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    await asking;

    expect(cubit.calls, ['cancelPassword']);
    expect(cubit.state.status, isNot(ImportStatus.awaitingPassword));
    expect(find.byKey(ImportKeys.passwordField), findsNothing);
  });

  testWidgets('the Cancel control declines the file and closes the prompt', (
    tester,
  ) async {
    final cubit = await pumpHome(tester);
    cubit.stopAtProtectedFile();

    final asking = askForSharedPasswords(home, cubit);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ImportKeys.passwordCancelButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    await asking;

    // Once, by the control itself. The sheet closing afterwards must not be
    // taken for a second refusal.
    expect(cubit.calls, ['cancelPassword']);
    expect(find.byKey(ImportKeys.passwordField), findsNothing);
  });

  testWidgets('one share finishing leaves the prompt of another alone', (
    tester,
  ) async {
    final first = await pumpHome(tester);
    final second = _ScriptedImport();
    addTearDown(second.close);

    // Bounded: the first share's progress indicator never settles.
    Future<void> pumpFrames() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    // The first share's protected file is answered and its import runs on,
    // with its sheet still up.
    first
      ..importGate = Completer<void>()
      ..stopAtProtectedFile();
    final askingFirst = askForSharedPasswords(home, first);
    await tester.pumpAndSettle();
    await answer(tester, 'first');

    // A second share arrives meanwhile and stops at a protected file of its
    // own, so its prompt opens above the first share's sheet.
    second.stopAtProtectedFile();
    var secondFinished = false;
    final askingSecond = askForSharedPasswords(
      home,
      second,
    ).then((_) => secondFinished = true);
    await pumpFrames();
    expect(find.byKey(ImportKeys.passwordField), findsOneWidget);

    first.importGate!.complete();
    await pumpFrames();

    // The first share closing its sheet used to close whichever sheet was on
    // top — this one — which declined a file nobody had been asked about.
    expect(second.calls, isEmpty);
    expect(secondFinished, isFalse);
    expect(second.state.status, ImportStatus.awaitingPassword);
    expect(find.byKey(ImportKeys.passwordField), findsOneWidget);
    await askingFirst;

    await answer(tester, 'second');
    await tester.pumpAndSettle();
    await askingSecond;

    expect(second.calls, ['password:second']);
    expect(find.byKey(ImportKeys.passwordField), findsNothing);
  });

  testWidgets('a share with no protected file is asked nothing', (
    tester,
  ) async {
    final cubit = await pumpHome(tester);

    await askForSharedPasswords(home, cubit);
    await tester.pump();

    expect(find.byKey(ImportKeys.passwordField), findsNothing);
    expect(cubit.calls, isEmpty);
  });
}

/// A staging directory no test reaches, because the script never copies.
Directory _neverStaged() =>
    throw StateError('the scripted import never stages');

String _neverCopied(CopyImportRequest request) =>
    throw StateError('the scripted import never copies');

/// A writer no test reaches.
class _NeverWrites implements DocumentWriter {
  @override
  Future<Result<Document>> save(
    Document document,
    List<DocumentPage> pages,
  ) async => throw StateError('the scripted import never writes');

  @override
  Future<Result<Document>> updateMetadata(Document document) async =>
      throw StateError('the scripted import never writes');
}
