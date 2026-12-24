/// Builds the running application.
///
/// This is the composition root proper: it resolves the platform primitives,
/// constructs every module in dependency order, assembles the screens, builds
/// the router over them and returns the configured root widget. `main.dart`
/// does nothing but run what this returns.
///
/// It is public and fully parameterised so the end-to-end suite boots *this*
/// application rather than a second wiring of its own that would drift from it.
/// Every parameter defaults to the production implementation, so a caller that
/// passes nothing gets exactly what a user gets, and a test passes only the
/// platform edges it has to replace.
library;

import 'dart:async';
import 'dart:io';

import 'package:doc_scanly/app/app.dart';
import 'package:doc_scanly/app/app_dependencies.dart';
import 'package:doc_scanly/app/cloud_library_reconciler.dart';
import 'package:doc_scanly/app/cloud_storage_module.dart';
import 'package:doc_scanly/app/composition_root.dart';
import 'package:doc_scanly/app/cpu_image_processing_backend.dart';
import 'package:doc_scanly/app/creation_module.dart';
import 'package:doc_scanly/app/document_creation_module.dart';
import 'package:doc_scanly/app/import_module.dart';
import 'package:doc_scanly/app/library_module.dart';
import 'package:doc_scanly/app/native_page_pixel_writer.dart';
import 'package:doc_scanly/app/page_render_job.dart';
import 'package:doc_scanly/app/pdf_editing_module.dart';
import 'package:doc_scanly/app/router/app_router.dart';
import 'package:doc_scanly/app/router/app_routes.dart';
import 'package:doc_scanly/app/router/route_gates.dart';
import 'package:doc_scanly/app/scanning_module.dart';
import 'package:doc_scanly/app/screens/app_screens_builder.dart';
import 'package:doc_scanly/app/screens/compress_pdf_route_screen.dart';
import 'package:doc_scanly/app/screens/home_refresh.dart';
import 'package:doc_scanly/app/screens/save_pdf_route_screen.dart';
import 'package:doc_scanly/app/screens/temporary_preview_passwords.dart';
import 'package:doc_scanly/app/settings_module.dart';
import 'package:doc_scanly/app/sharing_module.dart';
import 'package:doc_scanly/core/contracts/image_processing/image_processing.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/capture_staging.dart';
import 'package:doc_scanly/core/storage/legacy_public_library_migration.dart';
import 'package:doc_scanly/core/storage/public_storage/document_file_resolver.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';
import 'package:doc_scanly/core/storage/public_storage/public_storage_factory.dart';
import 'package:doc_scanly/core/storage/scratch_sweep.dart';
import 'package:doc_scanly/core/theme/theme_mode_controller.dart';
import 'package:doc_scanly/features/app_security/application/usecases/app_lock_usecases.dart';
import 'package:doc_scanly/features/app_security/domain/repositories/app_lock_repository.dart';
import 'package:doc_scanly/features/app_security/infrastructure/datasource/app_lock_host_channel.dart';
import 'package:doc_scanly/features/app_security/infrastructure/repositories/local_auth_authenticator.dart';
import 'package:doc_scanly/features/app_security/presentation/security_keys.dart';
import 'package:doc_scanly/features/app_security/presentation/widgets/app_lock_observer.dart';
import 'package:doc_scanly/features/app_settings/presentation/screens/settings_detail_screens.dart';
import 'package:doc_scanly/features/cloud_storage/application/usecases/adopt_device_library.dart';
import 'package:doc_scanly/features/cloud_storage/application/usecases/ensure_document_downloaded.dart';
import 'package:doc_scanly/features/cloud_storage/application/usecases/import_existing_cloud_folder.dart';
import 'package:doc_scanly/features/cloud_storage/domain/entities/storage_decision.dart';
import 'package:doc_scanly/features/cloud_storage/domain/entities/storage_location.dart';
import 'package:doc_scanly/features/cloud_storage/infrastructure/datasource/ios_icloud_channel.dart';
import 'package:doc_scanly/features/cloud_storage/infrastructure/datasource/storage_location_preferences.dart';
import 'package:doc_scanly/features/cloud_storage/presentation/cloud_storage_keys.dart';
import 'package:doc_scanly/features/document_creation/application/usecases/add_page.dart';
import 'package:doc_scanly/features/document_creation/application/usecases/render_page.dart';
import 'package:doc_scanly/features/document_creation/domain/creation_session.dart';
import 'package:doc_scanly/features/document_import/application/usecases/import_usecases.dart';
import 'package:doc_scanly/features/document_import/domain/import_rules.dart';
import 'package:doc_scanly/features/document_import/domain/repositories/import_repository.dart';
import 'package:doc_scanly/features/document_import/infrastructure/repositories/platform_import_sources.dart';
import 'package:doc_scanly/features/document_library/presentation/library_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/widgets/library_reconciler.dart';
import 'package:doc_scanly/features/document_scanning/domain/repositories/camera_capability_repository.dart';
import 'package:doc_scanly/features/document_scanning/domain/repositories/scanner_repository.dart';
import 'package:doc_scanly/features/document_scanning/infrastructure/camera_scanner_repository.dart';
import 'package:doc_scanly/features/document_sharing/domain/repositories/share_repository.dart';
import 'package:doc_scanly/features/document_sharing/domain/share_content.dart';
import 'package:doc_scanly/features/document_sharing/infrastructure/repositories/platform_share_repositories.dart';
import 'package:doc_scanly/features/document_viewer/domain/repositories/pdf_renderer.dart';
import 'package:doc_scanly/features/document_viewer/infrastructure/repositories/pdfrx_renderer.dart';
import 'package:doc_scanly/features/image_enhancement/infrastructure/datasource/native_image_processing_data_source.dart';
import 'package:doc_scanly/features/image_enhancement/infrastructure/repositories/native_first_image_renderer.dart';
import 'package:doc_scanly/features/onboarding/application/usecases/onboarding_usecases.dart';
import 'package:doc_scanly/features/onboarding/infrastructure/repositories/onboarding_repository_impl.dart';
import 'package:doc_scanly/features/pdf_editing/domain/repositories/pdf_editor_repository.dart';
import 'package:doc_scanly/features/pdf_editing/infrastructure/repositories/pdf_manipulator_editor.dart';
import 'package:doc_scanly/features/pdf_generation/presentation/screens/save_pdf_screen.dart';
import 'package:go_router/go_router.dart';
import 'package:isar_community/isar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

/// An already-open library database and the directory its derived files live in.
///
/// Supplied by an end-to-end flow so the run works against a temporary database
/// it owns and deletes, rather than the device's real library. Production
/// leaves it null, and the library opens Isar itself under Application Support
/// (`design.md` D4).
class LibraryOverride {
  /// Creates an override over an [isar] the caller opened and will close.
  const LibraryOverride({required this.isar, required this.documentsDirectory});

  /// The open database the library reads and writes.
  final Isar isar;

  /// Where derived files — thumbnails, not the PDFs themselves — are written.
  final Directory documentsDirectory;
}

/// The version shown on the About screen.
///
/// A constant rather than a `package_info_plus` lookup: the value is baked into
/// the build, and reading it asynchronously would make About the one screen
/// that has a loading state.
const appVersion = '1.0.0';

/// Builds the application and returns its root widget.
///
/// Awaits everything that must be resolved before the first frame — the
/// dependency graph, the platform directories, the library database, the stored
/// settings and both route gates — so the router's synchronous redirect has an
/// answer immediately and the first frame is already correct.
///
/// The platform edges below are parameters because each one binds something the
/// host test VM does not have. Each defaults to the production implementation,
/// so production behaviour is unchanged by their presence:
///
/// - [dependencies] — the cross-cutting graph. Defaults to
///   [buildAppDependencies]; a flow passes `buildFakeAppDependencies` for its
///   fixed clock, sequential ids and inline worker.
/// - [cacheDirectory] and [documentsDirectory] — resolved through
///   `path_provider` by default.
/// - [publicStore] — the user-visible library folder. Defaults to
///   [buildPublicFileStore], which is the one place that branches on the
///   operating system.
/// - [libraryOverride] — a temporary database, per [LibraryOverride].
/// - [scanner] — the device camera.
/// - [authenticator] — biometrics.
/// - [pdfRenderer] — pdfrx, which binds a native library.
/// - [pdfEditor] — one instance shared by generation and editing, so encryption
///   has one implementation rather than two that can drift.
/// - [share], [printer] and [exportPicker] — the system share sheet, print
///   dialogue and destination picker.
/// - [gallery], [files] and [sharedContent] — the system pickers and the
///   channel other applications share into DocScanly through.
///
/// [initialLocation] is where the router starts; the guard still redirects from
/// it, so a flow that wants the dashboard asks for [AppRoutes.home] and lets the
/// gates decide.
///
/// On iOS, [onRecompose] rebuilds the whole application from its host; the
/// storage screen's "Move documents to iCloud now" uses it to pass through
/// the migration gate. [continueLocalThisSession] is set only by that gate
/// when the user keeps the device library after a failed move.
Future<Widget> buildDocScanly({
  AppDependencies? dependencies,
  Directory? cacheDirectory,
  Directory? documentsDirectory,
  PublicFileStore? publicStore,
  LibraryOverride? libraryOverride,
  ScannerRepository? scanner,
  CameraCapabilityRepository? cameraCapabilities,
  DeviceAuthenticator authenticator = const LocalAuthAuthenticator(),
  PdfRenderer pdfRenderer = const PdfrxRenderer(),
  PdfEditorRepository? pdfEditor,
  ShareRepository share = const SystemShareRepository(),
  PrintRepository printer = const SystemPrintRepository(),
  ExportDocumentRepository exportPicker =
      const SystemExportDocumentRepository(),
  GalleryPicker gallery = const SystemGalleryPicker(),
  FileBrowser files = const SystemFileBrowser(),
  SharedContentSource? sharedContent,
  ICloudPlatformApi? iCloudPlatform,
  bool? isIOS,
  DirectoryPicker? pickSaveLocation,
  String initialLocation = AppRoutes.home,
  ImageProcessingBackend? imageProcessingBackend,
  Future<void> Function()? onRecompose,
  bool continueLocalThisSession = false,
}) async {
  // Awaited together rather than one after another: none needs the other, and
  // everything here happens before the first frame, so each avoidable round
  // trip is time the user spends looking at a blank screen. A supplied value
  // short-circuits its lookup, because a test has no plugin to answer it.
  final (resolvedDependencies, resolvedCache, resolvedDocuments) = await (
    dependencies == null
        ? buildAppDependencies()
        : Future<AppDependencies>.value(dependencies),
    cacheDirectory == null
        ? getApplicationCacheDirectory()
        : Future<Directory>.value(cacheDirectory),
    documentsDirectory == null
        ? getApplicationDocumentsDirectory()
        : Future<Directory>.value(documentsDirectory),
  ).wait;

  final supportsICloud = isIOS ?? Platform.isIOS;

  // Re-runs this whole composition with the same edges. Used by the startup
  // screens that stand in for the app until the storage authority is usable.
  Future<Widget> recompose({bool continueLocal = false}) => buildDocScanly(
    dependencies: resolvedDependencies,
    cacheDirectory: resolvedCache,
    documentsDirectory: resolvedDocuments,
    publicStore: publicStore,
    libraryOverride: libraryOverride,
    scanner: scanner,
    cameraCapabilities: cameraCapabilities,
    authenticator: authenticator,
    pdfRenderer: pdfRenderer,
    pdfEditor: pdfEditor,
    share: share,
    printer: printer,
    exportPicker: exportPicker,
    gallery: gallery,
    files: files,
    sharedContent: sharedContent,
    iCloudPlatform: iCloudPlatform,
    isIOS: isIOS,
    pickSaveLocation: pickSaveLocation,
    initialLocation: initialLocation,
    imageProcessingBackend: imageProcessingBackend,
    onRecompose: onRecompose,
    continueLocalThisSession: continueLocal,
  );

  // The confirmed "Use this device without iCloud" escape. Adoption only
  // touches preferences, so it is offered even when the iCloud check itself
  // failed. Its result is never ignored: a failed write keeps the user on
  // the unavailable screen *with an explanation* and the escape still there,
  // rather than recomposing onto the very library that was unavailable.
  final adoptDevice = AdoptDeviceLibrary(
    StorageLocationPreferences(resolvedDependencies.preferences),
  );
  Future<Widget> useDevice() async {
    final adopted = await adoptDevice();
    if (adopted case Failed()) {
      return CloudLibraryUnavailableApp(
        onRetry: recompose,
        onUseDevice: useDevice,
        useDeviceFailed: true,
      );
    }
    return recompose();
  }

  CloudStorageModule? cloudStorage;
  if (supportsICloud) {
    // This is a local compatibility migration and must precede authority
    // selection. Android performs its corresponding MediaStore migration in
    // MediaStorePublicFileStore.initialise and never constructs this module.
    final legacy = await LegacyPublicLibraryMigration(resolvedDocuments).run();
    final builtCloud = await buildCloudStorageModule(
      preferences: resolvedDependencies.preferences,
      documentsDirectory: resolvedDocuments,
      platform:
          iCloudPlatform ??
          IosICloudChannel(telemetry: resolvedDependencies.telemetry),
      continueLocalThisSession: continueLocalThisSession,
      // What could not be moved is tried again on the next start and lands
      // in the device library, so that has to still be the one in use then.
      legacyPayloadsPending: legacy.failedFiles > 0,
    );
    switch (builtCloud) {
      case Success(:final value):
        cloudStorage = value;
      case Failed():
        return CloudLibraryUnavailableApp(
          onRetry: recompose,
          onUseDevice: useDevice,
        );
    }

    final module = cloudStorage;

    switch (module.decision) {
      // The move runs before anything below is composed: the migration
      // inventories the device library once, so no screen may be able to write
      // a document while it copies (`design.md` D2).
      case MigrateToICloud():
        return CloudMigrationGateApp(
          runMigration: module.migrate,
          onFinished: recompose,
          onContinueLocal: () => recompose(continueLocal: true),
        );
      case ICloudUnavailable():
        return CloudLibraryUnavailableApp(
          onRetry: recompose,
          onUseDevice: useDevice,
        );
      case UseICloud() || UseLocal():
        break;
    }
  }

  // The user-visible library folder, and the only place a finished PDF is
  // written. Built before anything else that touches documents, because every
  // one of them addresses files through it (`design.md` D2).
  PublicFileStore store;
  if (publicStore != null) {
    store = publicStore;
  } else if (cloudStorage != null) {
    final module = cloudStorage;
    final authoritative = await module.authoritativeStore();
    if (authoritative case Success(:final value)) {
      store = value;
    } else {
      return CloudLibraryUnavailableApp(
        onRetry: recompose,
        onUseDevice: useDevice,
      );
    }
  } else {
    store = buildPublicFileStore(
      documentsDirectory: resolvedDocuments,
      cacheDirectory: resolvedCache,
      // Android 9 and older reach the shared Documents folder through the
      // filesystem, which needs a permission the user has to grant. The store
      // asks for it here, on its first use; newer versions never ask.
      permissions: resolvedDependencies.permissions,
    );
  }
  await store.initialise();

  // Private scratch space for half-built PDFs. Never the library folder: a
  // partial file there would be visible in the user's file browser.
  final workingDirectory = Directory('${resolvedCache.path}/working')
    ..createSync(recursive: true);

  // Whatever a killed run left in the private working folders. Awaited, and
  // done before anything below is built, because the first screen starts
  // using some of these folders straight away (the dashboard's thumbnails
  // read documents through `materialised`), and a sweep still running then
  // could delete a file that had only just been written.
  //
  // The folder a shared file is copied into on arrival is deliberately not
  // here: on a cold start caused by a share, that copy is made before this
  // code runs and is about to be imported.
  await emptyScratchDirectories([
    workingDirectory,
    Directory('${resolvedCache.path}/materialised'),
    Directory('${resolvedCache.path}/${ImportRules.stagingDirectoryName}'),
    Directory('${resolvedCache.path}/${ShareRules.stagingDirectoryName}'),
    Directory('${resolvedDocuments.path}/document-page-temporary'),
    // Captures and rendered pages of a scan that never reached "saved". No
    // creation session is carried into a new run, so none of these can still
    // be wanted. The render folder's name carries a version, so every folder
    // with that prefix is emptied: one left by an older build is as unwanted
    // as the current one, and nothing else would ever clear it.
    Directory('${resolvedCache.path}/${LocalScanStagingArea.directoryName}'),
    if (resolvedCache.existsSync())
      for (final entity in resolvedCache.listSync(followLinks: false))
        if (entity is Directory &&
            entity.uri.pathSegments
                .lastWhere((segment) => segment.isNotEmpty)
                .startsWith('renders-'))
          entity,
  ]);
  // The shared inbox is cleared by age instead. A copy older than a day was
  // left by a run that was killed before it could import or refuse the file,
  // and nothing else would ever remove it.
  await removeStaleScratchEntries([
    Directory('${resolvedCache.path}/${ImportRules.sharedInboxDirectoryName}'),
  ], olderThan: const Duration(days: 1));

  final localDocumentFiles = PublicStoreDocumentFileResolver(store);
  final usesICloudAuthority = cloudStorage?.authority == StorageLocation.iCloud;
  final documentFiles = usesICloudAuthority
      ? DownloadAwareDocumentFileResolver(
          delegate: localDocumentFiles,
          ensureReadable: (document, {onProgress}) =>
              EnsureDocumentDownloaded(cloudStorage!.cloud)(
                document.cloudRelativePath ?? document.relativePath,
                onProgress: onProgress,
              ),
        )
      : localDocumentFiles;

  // One renderer for the whole application: everything that shows a page goes
  // through it, so the row thumbnail, the crop screen and the generated PDF
  // cannot disagree about what the user's edits amount to.
  final renderer =
      imageProcessingBackend ??
      NativeFirstImageRenderer(
        native: NativeImageProcessingDataSource(
          backend: supportsICloud
              ? ImageProcessingBackendKind.iosCoreImage
              : ImageProcessingBackendKind.androidOpenGl,
        ),
        cpu: CpuImageProcessingBackend(resolvedDependencies.worker),
        telemetry: resolvedDependencies.telemetry,
      );
  final pixelWriter = NativePagePixelWriter(
    renderer,
    resolvedDependencies.idGenerator,
  );
  final renderPage = RenderPage(
    cacheDirectory: resolvedCache,
    sizeOf: readImageSize,
    render: pixelWriter.call,
    cancelRender: pixelWriter.cancel,
  );

  final scanning = buildScanningModule(
    directory: resolvedCache,
    renderPage: renderPage,
    permissions: resolvedDependencies.permissions,
    ids: resolvedDependencies.idGenerator,
    scanner: scanner,
    cameraCapabilities: cameraCapabilities,
    telemetry: resolvedDependencies.telemetry,
  );

  // Reconciliation needs to know how many pages a file it has never seen
  // holds. The renderer is the only thing that knows, and handing over the one
  // method keeps the library from depending on the viewer.
  final pageCountOf = RendererPdfInspector(pdfRenderer).pageCountOf;

  final library = libraryOverride == null
      ? await buildLibraryModule(
          store: store,
          preferences: resolvedDependencies.preferences,
          pageCountOf: pageCountOf,
          clock: resolvedDependencies.clock,
          ids: resolvedDependencies.idGenerator,
          secureStorage: resolvedDependencies.secureStorage,
          documentFileResolver: documentFiles,
        )
      : buildLibraryModuleOver(
          isar: libraryOverride.isar,
          documentsDirectory: libraryOverride.documentsDirectory,
          store: store,
          preferences: resolvedDependencies.preferences,
          pageCountOf: pageCountOf,
          clock: resolvedDependencies.clock,
          ids: resolvedDependencies.idGenerator,
          secureStorage: resolvedDependencies.secureStorage,
          documentFileResolver: documentFiles,
        );

  final cloudReconcile = usesICloudAuthority
      ? ReconcileCloudLibrary(
          cloud: cloudStorage!.cloud,
          documents: library.documents,
          folders: library.folders,
          forgetDocument: library.forgetDocument,
          clock: resolvedDependencies.clock,
          ids: resolvedDependencies.idGenerator,
        )
      : null;

  /// Returns whether the run changed what the library index holds.
  Future<bool> reconcileLibrary({bool force = false}) async {
    if (cloudReconcile == null) {
      final outcome = await library.reconcile(force: force);
      return outcome.valueOrNull?.changedAnything ?? false;
    }
    final outcome = await cloudReconcile();
    return outcome.valueOrNull?.changedAnything ?? false;
  }

  final settings = buildSettingsModule(
    preferences: resolvedDependencies.preferences,
    storageReader: library.storageSummaryReader,
    clock: resolvedDependencies.clock,
    // Read from secure storage, never preferences: an unprotected file can be
    // edited on a rooted device.
    isAppLockEnabled: () => IsAppLockEnabled(
      SecureAppLockConfiguration(resolvedDependencies.secureStorage),
    )(),
  );

  // Loaded once before any consumer is built, which primes the repository's
  // read model. Features read settings through `settingsModel.current` — the
  // last *successfully persisted* values — rather than hitting preferences on
  // every save (a disk read in the middle of document creation) or trusting a
  // widget to copy them across (which published defaults while loading).
  final settingsModel = settings.repository;
  await settings.load();

  // Seeded from the stored choice so the very first frame is already in the
  // right theme; a default-then-correct sequence would flash light before dark.
  final themeMode = ThemeModeController(
    themeModeFor(settingsModel.current.theme),
  );

  // One editor instance, shared: generation protects through it and the editing
  // feature manipulates through it, so encryption has one implementation rather
  // than two that can drift.
  final editor = pdfEditor ?? PdfManipulatorEditor();

  final creation = buildDocumentCreationModule(
    // Protecting a generated PDF reuses the editor that already does it, so
    // there is one implementation of encryption rather than two.
    protectPdf: (sourcePath, password) async {
      final destination = '$sourcePath.protected';
      final result = await editor.protect(
        sourcePath,
        destination,
        password: password,
      );
      return result.map((_) => destination);
    },
    candidatePageCountOf: editor.pageCountOf,
    workingDirectory: workingDirectory,
    publicStore: store,
    clock: resolvedDependencies.clock,
    ids: resolvedDependencies.idGenerator,
    documentReader: library.documentReader,
    documentWriter: library.documentWriter,
    namingPattern: () => settingsModel.current.namingPattern,
    // Shared with crop/enhance previews so saving uses the same native-first
    // GPU pipeline and CPU fallback rather than a second pixel implementation.
    renderPage: renderPage,
    telemetry: resolvedDependencies.telemetry,
  );

  // Route extras carry only this opaque handle. Full-resolution page paths and
  // any later password remain inside this composition-owned process memory.
  final savePdfSessions = SavePdfSessionRegistry();
  final previewPasswords = TemporaryPreviewPasswords();

  final importing = buildImportModule(
    renderer: pdfRenderer,
    documentWriter: library.documentWriter,
    store: store,
    cacheDirectory: resolvedCache,
    clock: resolvedDependencies.clock,
    ids: resolvedDependencies.idGenerator,
    worker: resolvedDependencies.worker,
    gallery: gallery,
    files: files,
    shared: sharedContent,
    resolveFolderId: library.folderIdAt,
  );

  // The creation flow: one page table, and the loop that fills it.
  final staging = CaptureStaging(resolvedCache);
  final creationFlow = CreationModule(
    staging: staging,
    renderPage: renderPage,
    stagePage: StagePageImage(staging, resolvedDependencies.idGenerator),
    addFromGallery: AddPagesFromGallery(
      importing.gallery.pickImages,
      StagePageImage(staging, resolvedDependencies.idGenerator),
    ),
    discardSession: DiscardCreationSession(staging),
    scanning: scanning,
    save: (pages, {required title, required folders, password, folderId}) =>
        creation.saveDocument(
          CreationSession.toBundle(pages),
          title: title,
          folders: folders,
          folderId: folderId,
        ),
    suggestName: () =>
        creation.generateName(settingsModel.current.namingPattern),
    store: store,
    resolveFolderId: library.folderIdAt,
    desiredCameraResolution: () => settingsModel.current.cameraResolution,
    openSavePdf: (context, session) {
      final handle = savePdfSessions.register(session);
      final route = SavePdfRoute(sessionHandle: handle);
      return context.push<Document>(route.location, extra: route);
    },
  );

  final editing = buildPdfEditingModule(
    editor: editor,
    documentReader: library.documentReader,
    documentWriter: library.documentWriter,
    secureStorage: resolvedDependencies.secureStorage,
    store: store,
    documentFiles: documentFiles,
    workingDirectory: workingDirectory,
    clock: resolvedDependencies.clock,
    ids: resolvedDependencies.idGenerator,
    // Lets Split take back its first half when the second cannot be
    // recorded, rather than leaving half a split in the library.
    removeRecord: (id) async {
      final pagesRemoved = await library.pages.deleteForDocument(id);
      if (pagesRemoved case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
      return library.documents.delete(id);
    },
  );

  final sharing = buildSharingModule(
    documentReader: library.documentReader,
    pageAccess: library.pageAccess,
    documentFiles: documentFiles,
    cacheDirectory: resolvedCache,
    worker: resolvedDependencies.worker,
    share: share,
    printer: printer,
    exporter: exportPicker,
    // Read at export time from the persisted settings, so every share surface
    // starts in the configured folder and a change applies immediately.
    defaultSaveLocation: () => settingsModel.current.saveLocation,
  );

  // Onboarding owns its own gate. The flag is read once here, before the first
  // frame, so the router's synchronous redirect has an answer immediately —
  // otherwise a first-time user would see Home flash before onboarding.
  final onboardingRepository = OnboardingRepositoryImpl(
    resolvedDependencies.preferences,
  );
  final onboardingGate = OnboardingGateImpl(
    IsOnboardingComplete(onboardingRepository).call,
  );

  // Read before the first frame, exactly like the onboarding gate: whether to
  // show the lock screen is decided synchronously, and a gate that had to guess
  // would show a document list for a frame behind an enabled lock.
  final storedLockConfiguration = SecureAppLockConfiguration(
    resolvedDependencies.secureStorage,
  );
  // The host is told whether the lock is on, because only the host can keep
  // the open document out of the app switcher's picture of the application.
  const lockHost = AppLockHostChannel();
  final lockGate = AppLockGateImpl(
    IsAppLockEnabled(storedLockConfiguration),
    onEnabledChanged: (enabled) =>
        unawaited(lockHost.setLockEnabled(enabled: enabled)),
  );
  // What the settings screen writes through. Wrapped so the gate hears of a
  // change the moment it is stored, rather than at the next launch: it answers
  // "is the lock on?" from memory when the application is hidden.
  final lockConfiguration = ObservedAppLockConfiguration(
    storedLockConfiguration,
    onChanged: lockGate.setEnabled,
    // Storage takes a moment to answer. The gate is told a change is on its
    // way, so an app hidden in that moment still locks once it has landed.
    onWriting: lockGate.willSetEnabled,
    onWriteFailed: lockGate.didNotSetEnabled,
  );

  // One reads preferences, the other secure storage, and neither needs the
  // other's answer — so they load concurrently. Both are still resolved before
  // the router is built, which is what the redirects depend on.
  await (onboardingGate.load(), lockGate.load()).wait;

  // Owned here rather than declared as a global, because the project bars
  // global mutable state: the router publishes route changes through it and
  // Home subscribes, so both have to be handed the same instance.
  final routeObserver = HomeRefreshObserver();

  // Kept as well as handed to the router: the lock screen is one of these
  // screens, and it is laid over the router by the root widget below rather
  // than being a route inside it.
  late final AppScreens screens;

  final router = createAppRouter(
    // The lock is not a redirect. A redirect replaces the page stack, which
    // would discard whatever the user was doing every time the app re-locked.
    guard: RouteGuard(onboardingGate: onboardingGate),
    initialLocation: initialLocation,
    observers: [routeObserver],
    screens: screens = buildAppScreens(
      library: library,
      creationFlow: creationFlow,
      importing: importing,
      sharing: sharing,
      editing: editing,
      settings: settings,
      permissions: resolvedDependencies.permissions,
      secureStorage: resolvedDependencies.secureStorage,
      documentFiles: documentFiles,
      themeMode: themeMode,
      appVersion: appVersion,
      lockGate: lockGate,
      lockConfiguration: lockConfiguration,
      onboardingRepository: onboardingRepository,
      onboardingGate: onboardingGate,
      authenticator: authenticator,
      pdfRenderer: pdfRenderer,
      routeObserver: routeObserver,
      loadCameraResolutions: scanning.loadCameraResolutions.call,
      savePdf: (_, handle) => SavePdfRouteScreen(
        sessionHandle: handle,
        sessions: savePdfSessions,
        previewPasswords: previewPasswords,
        renderPage: renderPage,
        initialQuality: settingsModel.current.pdfQuality,
        candidateRepository: creation.candidateRepository,
        documents: library.documentWriter,
        rollbackDocument: (documentId) async {
          final pagesRemoved = await library.pages.deleteForDocument(
            documentId,
          );
          if (pagesRemoved case Failed(:final failure)) {
            return Result<void>.failure(failure);
          }
          return library.documents.delete(documentId);
        },
        store: store,
        secrets: resolvedDependencies.secureStorage,
        clock: resolvedDependencies.clock,
        ids: resolvedDependencies.idGenerator,
        workingDirectory: workingDirectory,
        discardSession: creationFlow.discardSession,
      ),
      compressPdf: (_, id) => CompressPdfRouteScreen(
        documentId: id,
        previewPasswords: previewPasswords,
        documents: library.documentReader,
        writer: library.documentWriter,
        rollbackCopy: (copyId) async {
          final pagesRemoved = await library.pages.deleteForDocument(copyId);
          if (pagesRemoved case Failed(:final failure)) {
            return Result<void>.failure(failure);
          }
          return library.documents.delete(copyId);
        },
        restoreMetadata: (original) async {
          final restored = await library.documents.save(original);
          return restored.map<void>((_) {});
        },
        store: store,
        files: documentFiles,
        secrets: resolvedDependencies.secureStorage,
        candidateRepository: editing.candidateRepository,
        workingDirectory: workingDirectory,
        clock: resolvedDependencies.clock,
        ids: resolvedDependencies.idGenerator,
      ),
      pdfTemporaryPreview: (context, handle) => PdfTemporaryPreviewScreen(
        candidateHandle: handle,
        // A candidate for a protected document is encrypted like the result
        // will be, so the viewer needs its password to show it.
        surfaceBuilder: (_, candidateHandle) => PdfViewer.file(
          candidateHandle,
          passwordProvider: previewPasswords.providerFor(candidateHandle),
        ),
        onClose: context.pop,
      ),
      storageLocation: cloudStorage?.screen(
        onImportFolder: () async {
          await ImportExistingCloudFolder(
            cloud: cloudStorage!.cloud,
            importPath: (path) async {
              await for (final event in importing.importFiles([
                path,
              ], source: ImportSource.files)) {
                switch (event) {
                  case ImportedDocument():
                    return const Result<void>.success(null);
                  case ImportFailed(:final failure):
                    return Result<void>.failure(failure);
                  case ImportNeedsPassword():
                    return const Result<void>.failure(
                      Failure.auth(debugDetail: 'pdf_password_required'),
                    );
                  case ImportProgressed() || ImportReadyForReview():
                    continue;
                }
              }
              return const Result<void>.failure(
                Failure.import(unsupportedType: true),
              );
            },
          )();
        },
        onRecompose: onRecompose,
      ),
      storageLocationSummary: cloudStorage?.summary,
      onLibraryRefresh: () => reconcileLibrary(force: true),
      libraryRefreshKey: usesICloudAuthority
          ? CloudStorageKeys.libraryRefresh
          : null,
      pickSaveLocation: pickSaveLocation,
      openSystemSettings: resolvedDependencies.permissions.openSettings,
    ),
  );

  // Anything left by a run that was killed mid-session. Swept before the first
  // frame so a crash during creation does not leave full-resolution captures
  // occupying space the user cannot account for.
  unawaited(CaptureStaging(resolvedCache).sweepOrphans());

  // Wrapped outside the app, so the re-lock happens whatever route the user was
  // on when the phone went into a pocket.
  // Local to this composition, not global: the sweep is a once-per-launch
  // chore, deferred until after the first reconcile so it neither competes
  // with first-frame thumbnail work nor sweeps against a stale index.
  var sweptThumbnails = false;

  return AppLockObserver(
    key: SecurityKeys.appLockObserver,
    gate: lockGate,
    // The iOS host keeps its cover over the window until it hears this.
    onForegroundFrameDrawn: () => unawaited(lockHost.foregroundFrameDrawn()),
    child: LibraryReconciler(
      key: LibraryKeys.libraryReconciler,
      // The library folder is visible in the user's file browser, so it can
      // change while DocScanly is in the background. Reconciling on resume is
      // what makes that change appear when they come back.
      reconcile: () async {
        // Expiry is best-effort: a failed purge stays represented in Trash and
        // is retried on the next launch/resume, while reconciliation can still
        // adopt user-visible file changes immediately.
        await library.expireTrash();
        // Only on a real change: this runs on every resume, and a reload puts
        // Home back into its loading state.
        if (await reconcileLibrary()) routeObserver.libraryChanged();
        if (!sweptThumbnails) {
          sweptThumbnails = true;
          unawaited(library.sweepStaleThumbnails());
        }
      },
      externalTriggers: usesICloudAuthority
          ? cloudStorage!.cloud.identityChanges
          : null,
      child: DocScanlyApp(
        dependencies: resolvedDependencies,
        router: router,
        themeMode: themeMode,
        lockGate: lockGate,
        lockScreen: screens.unlock,
      ),
    ),
  );
}
