import 'dart:async';
import 'dart:io';

import 'package:doc_scanly/app/settings_module.dart';
import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/isolates/cancellation.dart';
import 'package:doc_scanly/core/jobs/pdf_jobs.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:doc_scanly/core/storage/storage_keys.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/app_settings/domain/app_settings.dart';
import 'package:doc_scanly/features/app_settings/infrastructure/repositories/preference_settings_repository.dart';
import 'package:doc_scanly/features/app_settings/presentation/cubit/settings_cubit.dart';
import 'package:doc_scanly/features/pdf_generation/application/usecases/pdf_generation_usecases.dart';
import 'package:doc_scanly/features/pdf_generation/application/usecases/save_pdf_workflow.dart';
import 'package:doc_scanly/features/pdf_generation/domain/pdf_composition.dart';
import 'package:doc_scanly/features/pdf_generation/domain/repositories/pdf_repository.dart';
import 'package:doc_scanly/features/pdf_generation/presentation/cubit/save_pdf_cubit.dart';
import 'package:doc_scanly/features/pdf_generation/presentation/pdf_keys.dart';
import 'package:doc_scanly/features/pdf_generation/presentation/screens/save_pdf_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'pdf_test_support.dart';

void main() {
  late Directory directory;
  late _Harness harness;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('save_pdf_component');
    harness = _Harness(directory);
  });

  tearDown(() async {
    await harness.cubit.close();
    if (directory.existsSync()) {
      directory.deleteSync(recursive: true);
    }
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SavePdfScreen(
          cubit: harness.cubit,
          onOpenPreview: harness.previews.add,
          onSaved: harness.saved.add,
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('default configuration calculates exact size', (tester) async {
    await pump(tester);
    await harness.cubit.load();
    await tester.pumpAndSettle();

    expect(find.byKey(PdfKeys.saveScreen), findsOneWidget);
    expect(find.byKey(PdfKeys.saveNameField), findsOneWidget);
    expect(find.text('PDF quality · 70%'), findsOneWidget);
    expect(find.text('Calculated size: 2.0 KB'), findsOneWidget);
    expect(find.byKey(PdfKeys.savePageQuality('page-0')), findsOneWidget);
  });

  testWidgets('opens at the persisted Settings default and a per-document '
      'override leaves that default alone', (tester) async {
    // The real settings repository, as the composition root uses it: the
    // value Settings persisted is the value the Save screen starts at.
    final preferences = InMemoryPreferenceStore();
    final settings = PreferenceSettingsRepository(preferences);
    await settings.load();
    await settings.savePdfQuality(PdfQualityPercent(value: 45));
    await harness.cubit.close();
    harness = _Harness(directory, initialQuality: settings.current.pdfQuality);

    await pump(tester);
    await harness.cubit.load();
    await tester.pumpAndSettle();

    expect(find.text('PDF quality · 45%'), findsOneWidget);
    expect(
      tester.widget<Slider>(find.byKey(PdfKeys.saveQualitySlider)).value,
      45,
    );

    harness.cubit.documentQualityChanged(40);
    await tester.pump();
    expect(harness.cubit.state.qualityPlan.documentQuality.value, 40);
    expect(settings.current.pdfQuality.value, 45);
    expect(
      (await preferences.readInt(PreferenceKeys.pdfQualityPercent)).valueOrNull,
      45,
    );
  });

  testWidgets(
    'a naming pattern changed in Settings prefills the next Save screen',
    (tester) async {
      // The real settings stack: Cubit → use case → repository → store.
      final settings = buildSettingsModule(
        preferences: InMemoryPreferenceStore(),
        storageReader: const _NoStorage(),
        clock: FixedClock(DateTime.utc(2026, 8, 8)),
      );
      await settings.load();
      final settingsCubit = SettingsCubit(
        settings.load,
        settings.update,
        settings.previewName,
        settings.storage,
        onThemeChanged: (_) {},
      );
      addTearDown(settingsCubit.close);
      await settingsCubit.load();
      expect(
        settings.repository.current.namingPattern,
        NamingPattern.dateAndTime,
      );

      await settingsCubit.setNamingPattern(NamingPattern.sequential);

      // What the composition root's `suggestName` does, read without a
      // restart and without the Settings screen being involved.
      final suggested = await GenerateDocumentName(
        FixedClock(DateTime.utc(2026, 8, 8)),
        StubDocumentReader(count: 4),
      )(settings.repository.current.namingPattern);
      await harness.cubit.close();
      harness = _Harness(directory, initialName: suggested);

      await pump(tester);

      expect(
        find.descendant(
          of: find.byKey(PdfKeys.saveNameField),
          matching: find.text('Scan 5'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('name, document quality, page override, and reset update state', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byKey(PdfKeys.saveNameField), 'Statement');
    harness.cubit.documentQualityChanged(80);
    await tester.pump();

    await tester.tap(find.byKey(PdfKeys.savePageQuality('page-0')));
    await tester.pumpAndSettle();
    final slider = tester.widget<Slider>(find.byKey(PdfKeys.pageQualitySlider));
    slider.onChanged!(40);
    await tester.pump();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(harness.cubit.state.name, 'Statement');
    expect(harness.cubit.state.qualityPlan.documentQuality.value, 80);
    expect(harness.cubit.state.qualityPlan.effectiveFor('page-0').value, 40);
    expect(find.byKey(PdfKeys.pageQualityResetAll), findsOneWidget);

    await tester.tap(find.byKey(PdfKeys.pageQualityResetAll));
    await tester.pumpAndSettle();
    expect(harness.cubit.state.hasPageOverrides, isFalse);
  });

  testWidgets('password dialog validates, enables status, and removes secret', (
    tester,
  ) async {
    await pump(tester);
    // Scrolled to first, as a user would: the form is taller than the
    // 800x600 test viewport.
    await tester.ensureVisible(find.byKey(PdfKeys.saveSetPassword));
    await tester.pump();
    await tester.tap(find.byKey(PdfKeys.saveSetPassword));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(PdfKeys.savePasswordField), 'alpha');
    await tester.enterText(
      find.byKey(PdfKeys.savePasswordConfirmField),
      'different',
    );
    await tester.tap(find.byKey(PdfKeys.savePasswordDialogConfirm));
    await tester.pump();
    expect(find.text('The passwords do not match.'), findsOneWidget);

    await tester.enterText(
      find.byKey(PdfKeys.savePasswordConfirmField),
      'alpha',
    );
    await tester.tap(find.byKey(PdfKeys.savePasswordDialogConfirm));
    await tester.pumpAndSettle();
    expect(find.byKey(PdfKeys.savePasswordEnabled), findsOneWidget);
    expect(find.text('alpha'), findsNothing);

    // Scrolled to first, as a user would: the form is taller than the
    // 800x600 test viewport.
    await tester.ensureVisible(find.byKey(PdfKeys.saveRemovePassword));
    await tester.pump();
    await tester.tap(find.byKey(PdfKeys.saveRemovePassword));
    await tester.pumpAndSettle();
    expect(harness.cubit.state.passwordEnabled, isFalse);
  });

  testWidgets('Preview opens only after successful candidate preparation', (
    tester,
  ) async {
    await pump(tester);

    // Scrolled to first, as a user would: the form is taller than the
    // 800x600 test viewport.
    await tester.ensureVisible(find.byKey(PdfKeys.savePreviewButton));
    await tester.pump();
    await tester.tap(find.byKey(PdfKeys.savePreviewButton));
    await tester.pumpAndSettle();

    expect(harness.previews, hasLength(1));
    expect(find.byKey(PdfKeys.jobProgressDialog), findsNothing);
    expect(harness.cubit.state.document, isNull);
  });

  testWidgets('cancelling modal Preview keeps configuration on Save', (
    tester,
  ) async {
    harness.repository.hold = true;
    await pump(tester);

    // Scrolled to first, as a user would: the form is taller than the
    // 800x600 test viewport.
    await tester.ensureVisible(find.byKey(PdfKeys.savePreviewButton));
    await tester.pump();
    await tester.tap(find.byKey(PdfKeys.savePreviewButton));
    await tester.pump();
    expect(find.byKey(PdfKeys.jobProgressDialog), findsOneWidget);
    await tester.tap(find.byKey(PdfKeys.jobCancelButton));
    await tester.pumpAndSettle();

    expect(harness.previews, isEmpty);
    expect(find.byKey(PdfKeys.saveScreen), findsOneWidget);
    expect(harness.cubit.state.name, 'Invoice');
  });

  testWidgets(
    'calculation failure offers Retry without blocking Preview or Save',
    (tester) async {
      harness.repository.failure = const Failure.pdf(debugDetail: 'offline');
      await pump(tester);
      await harness.cubit.load();
      await tester.pumpAndSettle();

      expect(find.byKey(PdfKeys.outputSizeRetry), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(PdfKeys.savePreviewButton))
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(PdfKeys.saveConfirmButton))
            .onPressed,
        isNotNull,
      );

      harness.repository.failure = null;
      await tester.tap(find.byKey(PdfKeys.outputSizeRetry));
      await tester.pumpAndSettle();
      expect(find.text('Calculated size: 2.0 KB'), findsOneWidget);
    },
  );

  testWidgets('Save without Preview commits once and reports completion', (
    tester,
  ) async {
    await pump(tester);

    // Scrolled to first, as a user would: the form is taller than the
    // 800x600 test viewport.
    await tester.ensureVisible(find.byKey(PdfKeys.saveConfirmButton));
    await tester.pump();
    await tester.tap(find.byKey(PdfKeys.saveConfirmButton));
    await tester.runAsync(() async {
      for (
        var attempt = 0;
        attempt < 20 && harness.cubit.state.document == null;
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();

    expect(harness.writer.saved, hasLength(1));
    expect(harness.cubit.state.commit, isA<AsyncJobSucceeded>());
    expect(harness.cubit.state.document, isNotNull);
    expect(harness.saved, hasLength(1));
    expect(harness.previews, isEmpty);
  });

  testWidgets('a failed Save says so, and Try again saves', (tester) async {
    // The regression: the progress dialog closed and the screen looked
    // exactly as it had before Save was pressed.
    harness.repository.failure = const Failure.storageFull();
    await pump(tester);

    await tester.ensureVisible(find.byKey(PdfKeys.saveConfirmButton));
    await tester.pump();
    await tester.tap(find.byKey(PdfKeys.saveConfirmButton));
    await tester.pumpAndSettle();

    expect(find.byKey(PdfKeys.jobProgressDialog), findsNothing);
    expect(find.byKey(PdfKeys.errorView), findsOneWidget);
    expect(find.text('The PDF could not be saved'), findsOneWidget);
    expect(harness.saved, isEmpty);

    harness.repository.failure = null;
    await tester.ensureVisible(find.byKey(PdfKeys.errorRetryButton));
    await tester.pump();
    await tester.tap(find.byKey(PdfKeys.errorRetryButton));
    await tester.runAsync(() async {
      for (
        var attempt = 0;
        attempt < 20 && harness.cubit.state.document == null;
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();

    expect(harness.saved, hasLength(1));
    expect(find.byKey(PdfKeys.errorView), findsNothing);
  });

  testWidgets('a failed Preview says so, and Try again previews', (
    tester,
  ) async {
    harness.repository.failure = const Failure.pdf();
    await pump(tester);

    await tester.ensureVisible(find.byKey(PdfKeys.savePreviewButton));
    await tester.pump();
    await tester.tap(find.byKey(PdfKeys.savePreviewButton));
    await tester.pumpAndSettle();

    expect(find.byKey(PdfKeys.jobProgressDialog), findsNothing);
    expect(find.byKey(PdfKeys.errorView), findsOneWidget);
    expect(find.text('The preview could not be prepared'), findsOneWidget);
    expect(harness.previews, isEmpty);

    harness.repository.failure = null;
    await tester.ensureVisible(find.byKey(PdfKeys.errorRetryButton));
    await tester.pump();
    await tester.tap(find.byKey(PdfKeys.errorRetryButton));
    await tester.pumpAndSettle();

    expect(harness.previews, hasLength(1));
    expect(find.byKey(PdfKeys.errorView), findsNothing);
  });

  testWidgets('a job that throws still closes its progress dialog', (
    tester,
  ) async {
    harness.repository.error = StateError('defect');
    await pump(tester);

    await tester.ensureVisible(find.byKey(PdfKeys.saveConfirmButton));
    await tester.pump();
    await tester.tap(find.byKey(PdfKeys.saveConfirmButton));
    await tester.pumpAndSettle();

    expect(find.byKey(PdfKeys.jobProgressDialog), findsNothing);
    expect(find.byKey(PdfKeys.errorView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('system back during Preview stops the job', (tester) async {
    // The regression: back dismissed the dialog and the job ran on unseen.
    harness.repository.hold = true;
    await pump(tester);

    await tester.ensureVisible(find.byKey(PdfKeys.savePreviewButton));
    await tester.pump();
    await tester.tap(find.byKey(PdfKeys.savePreviewButton));
    await tester.pump();
    expect(find.byKey(PdfKeys.jobProgressDialog), findsOneWidget);
    harness.repository.hold = false;

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(harness.cubit.state.preview, isA<AsyncJobCancelled>());
    expect(find.byKey(PdfKeys.jobProgressDialog), findsNothing);
    expect(find.byKey(PdfKeys.saveScreen), findsOneWidget);
    expect(harness.previews, isEmpty);
  });

  testWidgets('system back keeps the dialog until the job has stopped', (
    tester,
  ) async {
    // A job that does not stop at once: the dialog must stay over the form
    // for as long as the Save is still at work.
    harness.repository.ignoreCancellation = true;
    harness.repository.hold = true;
    await pump(tester);

    await tester.ensureVisible(find.byKey(PdfKeys.saveConfirmButton));
    await tester.pump();
    await tester.tap(find.byKey(PdfKeys.saveConfirmButton));
    await tester.pump();
    expect(find.byKey(PdfKeys.jobProgressDialog), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byKey(PdfKeys.jobProgressDialog), findsOneWidget);

    harness.repository.release();
    await tester.pumpAndSettle();

    expect(find.byKey(PdfKeys.jobProgressDialog), findsNothing);
    expect(find.byKey(PdfKeys.saveScreen), findsOneWidget);
    expect(harness.saved, isEmpty);
  });

  testWidgets('temporary preview is read-only and closes explicitly', (
    tester,
  ) async {
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: PdfTemporaryPreviewScreen(
          candidateHandle: 'candidate-1',
          surfaceBuilder: (_, handle) => Text('render:$handle'),
          onClose: () => closed = true,
        ),
      ),
    );

    expect(find.byKey(PdfKeys.temporaryPreviewScreen), findsOneWidget);
    expect(find.text('render:candidate-1'), findsOneWidget);
    await tester.tap(find.byKey(PdfKeys.temporaryPreviewClose));
    expect(closed, isTrue);
  });
}

class _Harness {
  _Harness(
    this.directory, {
    PdfQualityPercent? initialQuality,
    String initialName = 'Invoice',
  }) : repository = _Repository(directory),
       writer = _Writer() {
    final cache = SavePdfCandidateCache();
    cubit = SavePdfCubit(
      pages: _pages,
      initialName: initialName,
      initialQuality: initialQuality ?? PdfQualityPercent(value: 70),
      calculate: CalculateSavePdfSize(
        repository,
        cache,
        debounce: Duration.zero,
      ),
      preparePreview: PrepareSavePdfPreview(repository, cache),
      save: SaveGeneratedPdf(
        repository: repository,
        cache: cache,
        documents: writer,
        rollbackDocument: (_) async => const Result<void>.success(null),
        store: InMemoryPublicFileStore(),
        secrets: InMemorySecureStore(),
        clock: FixedClock(DateTime.utc(2026, 8, 8)),
        ids: SequentialIdGenerator(prefix: 'document'),
        workingDirectory: directory,
        completeSession: () async {},
      ),
      requestFactory: ({required name, required qualityPlan, password}) =>
          _request(name, qualityPlan, password),
    );
  }

  final Directory directory;
  final _Repository repository;
  final _Writer writer;
  late final SavePdfCubit cubit;
  final List<String> previews = <String>[];
  final List<Document> saved = <Document>[];
}

const _pages = <PageRef>[
  PageRef(id: PageId('page-0'), imagePath: '/page-0.jpg'),
  PageRef(id: PageId('page-1'), imagePath: '/page-1.jpg'),
];

SavePdfWorkflowRequest _request(
  String name,
  PageQualityPlan plan,
  String? password,
) {
  final qualities = <int>[
    for (final page in _pages) plan.effectiveFor(page.id.value).value,
  ];
  final fingerprint = PdfCandidateFingerprint(
    sourceIdentity: 'session',
    configurationIdentity: name,
    orderedPageQualities: qualities,
    isProtected: password != null,
  );
  return SavePdfWorkflowRequest(
    title: name,
    folders: const <String>[],
    sourcePages: _pages,
    candidateRequest: GeneratedPdfCandidateRequest(
      pages: <GeneratedPdfCandidatePage>[
        for (var index = 0; index < _pages.length; index++)
          GeneratedPdfCandidatePage(
            stableId: _pages[index].id.value,
            page: PdfPageSpec(
              imagePath: _pages[index].imagePath,
              rotation: _pages[index].rotation,
            ),
            quality: PdfQualityPercent(value: qualities[index]),
          ),
      ],
      fingerprint: fingerprint,
      password: password,
    ),
  );
}

class _Repository implements GeneratedPdfCandidateRepository {
  _Repository(this.directory);

  final Directory directory;
  int builds = 0;
  bool hold = false;
  Failure? failure;

  /// Thrown by every build, standing in for a defect below the use cases.
  Error? error;

  /// Makes a held build wait for [release] rather than for cancellation, the
  /// way real work only notices a cancellation at its next checkpoint.
  bool ignoreCancellation = false;

  final List<Completer<void>> _held = <Completer<void>>[];

  /// Lets every held build go on.
  void release() {
    for (final completer in _held) {
      completer.complete();
    }
    _held.clear();
  }

  @override
  Future<Result<PdfCandidate>> buildCandidate(
    GeneratedPdfCandidateRequest request, {
    required CancellationToken token,
    required PdfCandidateProgress onProgress,
  }) async {
    builds++;
    final thrown = error;
    if (thrown != null) throw thrown;
    if (hold && ignoreCancellation) {
      final completer = Completer<void>();
      _held.add(completer);
      await completer.future;
    } else if (hold) {
      await token.onCancel.first;
    }
    if (token.isCancelled) {
      return const Result<PdfCandidate>.failure(Failure.cancelled());
    }
    final configured = failure;
    if (configured != null) {
      return Result<PdfCandidate>.failure(configured);
    }
    onProgress(JobProgress(percent: 50));
    final path = '${directory.path}/candidate-$builds.pdf';
    File(path).writeAsBytesSync(List<int>.filled(2048, builds));
    return Result<PdfCandidate>.success(
      PdfCandidate(
        handle: path,
        exactBytes: 2048,
        pageCount: request.pages.length,
        fingerprint: request.fingerprint,
      ),
    );
  }

  @override
  Future<void> discard(PdfCandidate candidate) async {
    final file = File(candidate.handle);
    if (file.existsSync()) {
      file.deleteSync();
    }
  }

  @override
  Future<Result<ComposedPdf>> promote(
    PdfCandidate candidate, {
    required String destinationPath,
    required CancellationToken token,
  }) async {
    File(candidate.handle).copySync(destinationPath);
    File(candidate.handle).deleteSync();
    return Result<ComposedPdf>.success(
      ComposedPdf(
        filePath: destinationPath,
        sizeInBytes: candidate.exactBytes,
        pageCount: candidate.pageCount,
      ),
    );
  }

  @override
  Future<Result<PdfCandidate>> verifyCandidate(
    PdfCandidate candidate, {
    String? password,
  }) async => Result<PdfCandidate>.success(candidate);
}

class _Writer implements DocumentWriter {
  final List<Document> saved = <Document>[];

  @override
  Future<Result<Document>> save(
    Document document,
    List<DocumentPage> pages,
  ) async {
    saved.add(document);
    return Result<Document>.success(document);
  }

  @override
  Future<Result<Document>> updateMetadata(Document document) async =>
      Result<Document>.success(document);
}

/// A storage reader the naming test never needs to answer meaningfully.
class _NoStorage implements StorageSummaryReader {
  const _NoStorage();

  @override
  Future<Result<StorageSummary>> summary() async =>
      const Result<StorageSummary>.success(
        StorageSummary(documentCount: 0, totalBytes: 0),
      );
}
