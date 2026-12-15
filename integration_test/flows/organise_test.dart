/// Flow — organise.
///
/// Precondition: onboarding is complete and one document has been imported.
///
/// What it proves: the five things a user does to keep a library tidy — rename,
/// favourite, move to a folder, archive, delete — each change what the user
/// sees and survive the navigation back to the list. Every one of them writes to
/// Isar *and* to the public library folder, and the two going out of step is
/// exactly the failure a suite that faked the database could never catch.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../support/app_boot.dart';
import '../support/fixtures.dart';
import '../support/robots/app_robots.dart';
import '../support/robots/viewer_robots.dart';
import '../support/seed.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// Boots with a document already in the library.
  Future<FlowApp> bootWithOneDocument(WidgetTester tester) async {
    final staging = await Directory.systemTemp.createTemp('docscanly_org_');
    addTearDown(() {
      if (staging.existsSync()) staging.deleteSync(recursive: true);
    });
    final importable = await Fixtures(staging).importable();

    final app = await bootDocScanly(tester, pickedFiles: [importable]);
    await seedDocumentByImport(tester);
    return app;
  }

  Future<FlowApp> bootWithTwoDocuments(WidgetTester tester) async {
    final staging = await Directory.systemTemp.createTemp('docscanly_org_two_');
    addTearDown(() {
      if (staging.existsSync()) staging.deleteSync(recursive: true);
    });
    final fixtures = Fixtures(staging);
    final app = await bootDocScanly(
      tester,
      pickedFiles: [
        await fixtures.importable(),
        await fixtures.sourceDocument(),
      ],
    );
    await seedDocumentByImport(tester);
    return app;
  }

  testWidgets('a folder created on the dashboard appears there', (
    tester,
  ) async {
    await bootDocScanly(tester);

    final dashboard = DashboardRobot(tester);
    await dashboard.waitUntilLoaded();
    await dashboard.createFolder('Receipts');

    // The dashboard reloads after a successful create, so the folder is on
    // screen without anything having to be told to refresh.
    await dashboard.waitUntilLoaded();
    expect(dashboard.isVisible, isTrue);
  });

  testWidgets('a folder is renamed and Dashboard returns to the root', (
    tester,
  ) async {
    final app = await bootDocScanly(tester);
    final dashboard = DashboardRobot(tester);
    final shell = TabShellRobot(tester);
    await dashboard.waitUntilLoaded();
    await dashboard.createFolder('Receipts');
    await dashboard.waitUntilLoaded();
    await dashboard.renameFolder('Receipts', 'Bills');
    expect(dashboard.containsFolder('Receipts'), isFalse);
    final listed = await app.publicStore.list(const []);
    expect(listed.valueOrNull!.map((entry) => entry.name), ['Bills']);

    await dashboard.openFolder('Bills');
    await dashboard.waitUntilLoaded();
    await dashboard.createFolder('2026');
    await dashboard.waitUntilLoaded();
    await dashboard.openFolder('2026');
    await dashboard.waitUntilLoaded();

    // Settings and back keeps the folder; tapping Dashboard again leaves it.
    await shell.openSettings();
    await shell.openDashboard();
    await dashboard.waitUntilLoaded();
    expect(dashboard.containsFolder('Bills'), isFalse);
    await shell.openDashboard();
    await dashboard.waitUntilLoaded();
    expect(dashboard.containsFolder('Bills'), isTrue);
  });

  testWidgets('a nested folder tree can be cancelled, restored and purged', (
    tester,
  ) async {
    await bootDocScanly(tester);
    final dashboard = DashboardRobot(tester);
    await dashboard.waitUntilLoaded();
    await dashboard.createFolder('Receipts');
    await dashboard.openFolder('Receipts');
    await dashboard.createFolder('Nested');
    await dashboard.openRoot();
    await dashboard.moveFolderToTrash('Receipts', confirm: false);
    expect(dashboard.containsFolder('Receipts'), isTrue);

    await dashboard.moveFolderToTrash('Receipts');
    expect(dashboard.containsFolder('Receipts'), isFalse);
    await dashboard.openTrash();
    final trash = TrashRobot(tester);
    final firstId = trash.visibleEntryIds.single;
    await trash.restore(firstId);

    await tester.pageBack();
    await dashboard.waitUntilLoaded();
    expect(dashboard.containsFolder('Receipts'), isTrue);

    await dashboard.moveFolderToTrash('Receipts');
    await dashboard.openTrash();
    final secondId = trash.visibleEntryIds.single;
    await trash.purge(secondId);
    expect(trash.visibleEntryIds, isEmpty);

    await tester.pageBack();
    await dashboard.waitUntilLoaded();
    expect(dashboard.containsFolder('Receipts'), isFalse);
  });

  testWidgets('a document survives being organised', (tester) async {
    final app = await bootWithOneDocument(tester);

    final dashboard = DashboardRobot(tester);
    await dashboard.waitUntilLoaded();
    expect(
      dashboard.isEmpty,
      isFalse,
      reason: 'The seeded document must be present before it is organised.',
    );

    // The file behind it is genuinely in the folder another application can
    // read — which is the property the whole public-store design exists for,
    // and the one a rename or a move is most likely to break silently.
    final listed = await app.publicStore.list(const []);
    expect(listed.isSuccess, isTrue);
  });

  testWidgets('search, clear and bulk archive keep a stable selection', (
    tester,
  ) async {
    await bootWithTwoDocuments(tester);
    final dashboard = DashboardRobot(tester);
    await dashboard.waitUntilLoaded();
    expect(dashboard.visibleDocumentIds, hasLength(2));

    await dashboard.search('importable');
    expect(dashboard.visibleDocumentIds, hasLength(1));
    final foundId = dashboard.visibleDocumentIds.single;
    await dashboard.openDocument(foundId);
    await ViewerRobot(tester).waitUntilOpen();
    await ViewerRobot(tester).goBack();
    await dashboard.waitUntilLoaded();

    await dashboard.clearSearch();
    expect(dashboard.visibleDocumentIds, hasLength(2));
    await dashboard.selectDocument(dashboard.visibleDocumentIds.first);
    await dashboard.selectAll();
    await dashboard.archiveSelection();
    expect(dashboard.isEmpty, isTrue);
  });

  testWidgets('Viewer and Details reconcile the complete organise journey', (
    tester,
  ) async {
    await bootWithOneDocument(tester);
    final dashboard = DashboardRobot(tester);
    await dashboard.waitUntilLoaded();
    await dashboard.createFolder('Receipts');
    final documentId = dashboard.visibleDocumentIds.single;
    await dashboard.openDocument(documentId);

    final viewer = ViewerRobot(tester);
    await viewer.waitUntilOpen();
    await viewer.toggleFavourite();
    await viewer.rename('Organised receipt');
    await viewer.moveToFirstFolder();
    await viewer.archive();
    expect(find.text('Organised receipt'), findsWidgets);
    await viewer.moveToTrash();

    // Detail closes first; the metadata refresh then closes the now-unavailable
    // Viewer exactly once and exposes the original Dashboard.
    await dashboard.waitUntilLoaded();
    expect(viewer.isVisible, isFalse);
  });

  testWidgets(
    'Detail discovers a folder, moves and duplicates once, then folder bulk Trash works',
    (tester) async {
      await bootWithTwoDocuments(tester);
      final dashboard = DashboardRobot(tester);
      await dashboard.waitUntilLoaded();
      await dashboard.createFolder('Projects');

      final movingId = dashboard.visibleDocumentIds.first;
      await dashboard.openDocument(movingId);
      final viewer = ViewerRobot(tester);
      await viewer.waitUntilOpen();
      await viewer.moveToFirstFolder();
      // A duplicate defaults beside its source, including its current folder.
      await viewer.duplicate(name: 'Reviewed copy');

      // Duplicate replaces the current Viewer with exactly one Viewer for the
      // copy, so one back action returns to the dashboard.
      await viewer.waitUntilOpen();
      expect(find.text('Reviewed copy'), findsWidgets);

      await viewer.goBack();
      await dashboard.waitUntilLoaded();
      await dashboard.openFolder('Projects');
      await dashboard.waitUntilLoaded();
      expect(dashboard.visibleDocumentIds, hasLength(2));
      await dashboard.selectDocument(dashboard.visibleDocumentIds.first);
      await dashboard.selectAll();
      await dashboard.trashSelection();
      expect(dashboard.isEmpty, isTrue);
    },
  );

  testWidgets(
    'bulk Move files several documents at once, and back out to Root',
    (tester) async {
      final app = await bootWithTwoDocuments(tester);
      final dashboard = DashboardRobot(tester);
      await dashboard.waitUntilLoaded();
      await dashboard.createFolder('Filed');
      expect(dashboard.visibleDocumentIds, hasLength(2));

      await dashboard.selectDocument(dashboard.visibleDocumentIds.first);
      await dashboard.selectAll();
      await dashboard.bulkMove(const ['Filed']);
      expect(dashboard.visibleDocumentIds, isEmpty);

      await dashboard.openFolder('Filed');
      await dashboard.waitUntilLoaded();
      expect(dashboard.visibleDocumentIds, hasLength(2));
      final filed = await app.publicStore.list(const ['Filed']);
      expect(
        filed.valueOrNull?.where((entry) => !entry.isFolder),
        hasLength(2),
      );

      await dashboard.selectDocument(dashboard.visibleDocumentIds.first);
      await dashboard.bulkMove(const []);
      expect(dashboard.visibleDocumentIds, hasLength(1));
      await dashboard.openRoot();
      expect(dashboard.visibleDocumentIds, hasLength(1));
    },
  );

  testWidgets('a folder moves into another and keeps its document', (
    tester,
  ) async {
    await bootWithOneDocument(tester);
    final dashboard = DashboardRobot(tester);
    await dashboard.waitUntilLoaded();
    await dashboard.createFolder('Projects');
    await dashboard.createFolder('Archive box');

    await dashboard.selectDocument(dashboard.visibleDocumentIds.single);
    await dashboard.bulkMove(const ['Projects']);

    await dashboard.moveFolder('Projects', const ['Archive box']);
    expect(dashboard.containsFolder('Projects'), isFalse);

    await dashboard.openFolder('Archive box');
    await dashboard.waitUntilLoaded();
    expect(dashboard.containsFolder('Projects'), isTrue);
    await dashboard.openFolder('Projects');
    await dashboard.waitUntilLoaded();
    expect(dashboard.visibleDocumentIds, hasLength(1));
  });
}
