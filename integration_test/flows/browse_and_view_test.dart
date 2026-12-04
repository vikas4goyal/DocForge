/// Flow — browse and view.
///
/// Precondition: onboarding is complete and one document has been imported.
///
/// What it proves: a dashboard document opens Viewer directly, Details is a
/// metadata-only route over it, and Back returns to the same dashboard.
library;

import 'dart:io';

import 'package:doc_scanly/core/storage/storage_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/library_dashboard_keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../support/app_boot.dart';
import '../support/fixtures.dart';
import '../support/robots/app_robots.dart';
import '../support/robots/library_robots.dart';
import '../support/robots/viewer_robots.dart';
import '../support/seed.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a dashboard document opens through detail and comes back', (
    tester,
  ) async {
    final staging = await Directory.systemTemp.createTemp('docscanly_browse_');
    addTearDown(() {
      if (staging.existsSync()) staging.deleteSync(recursive: true);
    });
    final importable = await Fixtures(staging).importable();

    final app = await bootDocScanly(tester, pickedFiles: [importable]);
    await seedDocumentByImport(tester);

    final dashboard = DashboardRobot(tester);
    await dashboard.waitUntilLoaded();
    expect(dashboard.isEmpty, isFalse);

    // Read the stable row identifier from what the user can see, then drive the
    // same dashboard → Viewer route that production composition owns.
    final visibleIds = dashboard.visibleDocumentIds;
    expect(visibleIds, hasLength(1));
    expect(dashboard.gridColumnCount, 2);
    await dashboard.chooseDisplaySize(DashboardKeys.displaySizeSmall);
    expect(dashboard.gridColumnCount, 3);
    expect(
      (await app.dependencies.preferences.readString(
        PreferenceKeys.libraryDisplayDensity,
      )).valueOrNull,
      'small',
    );
    await dashboard.waitForDocumentThumbnail(visibleIds.single);
    await dashboard.openDocument(visibleIds.single);

    // The viewer renders through the real pdfrx surface, so reaching a page
    // view means the renderer genuinely parsed the file the import produced —
    // which no host test could establish.
    final viewer = ViewerRobot(tester);
    await viewer.waitUntilOpen();
    expect(viewer.hasFailed, isFalse);

    await viewer.openDetails();
    final detail = DocumentDetailRobot(tester);
    await detail.waitUntilVisible();
    await tester.pageBack();
    await viewer.waitUntilOpen();

    await viewer.openCompress();
    await CompressPdfRobot(tester).waitUntilCalculated();
    await PdfEditRobot(tester).close();
    await viewer.waitUntilOpen();

    await viewer.openSplit();
    await PdfEditRobot(tester).waitUntilSplitNaming();
    await PdfEditRobot(tester).close();
    await viewer.waitUntilOpen();

    await viewer.openWatermark();
    await PdfEditRobot(tester).waitUntilFocused();
    await PdfEditRobot(tester).close();
    await viewer.waitUntilOpen();

    await viewer.openPassword();
    await PdfEditRobot(tester).waitUntilFocused();
    await PdfEditRobot(tester).close();
    await viewer.waitUntilOpen();

    await viewer.goBack();
    await dashboard.waitUntilLoaded();
    expect(dashboard.isEmpty, isFalse);
    expect(dashboard.gridColumnCount, 3);
  });

  testWidgets(
    'an unchanged thumbnail shows without a loader after relaunch and a move',
    (tester) async {
      final staging = await Directory.systemTemp.createTemp(
        'docscanly_thumbs_',
      );
      addTearDown(() {
        if (staging.existsSync()) staging.deleteSync(recursive: true);
      });
      final importable = await Fixtures(staging).importable();
      final app = await bootDocScanly(tester, pickedFiles: [importable]);
      await seedDocumentByImport(tester);

      final dashboard = DashboardRobot(tester);
      await dashboard.waitUntilLoaded();
      final id = dashboard.visibleDocumentIds.single;
      await dashboard.waitForRenderedThumbnail(id);

      // A cold launch: every widget and Cubit is new, and only the disk cache
      // can know the thumbnail was rendered before.
      await app.relaunch();
      await dashboard.expectThumbnailWithoutLoader(id);

      // A move changes where the file is, not what is in it.
      await dashboard.createFolder('Kept');
      await dashboard.selectDocument(id);
      await dashboard.bulkMove(const ['Kept']);
      await dashboard.openFolder('Kept');
      await dashboard.expectThumbnailWithoutLoader(id);
    },
  );
}
