/// Robots for the screens that stand around the application: onboarding, the
/// lock, the tab shell, the dashboard and settings.
library;

import 'package:doc_scanly/features/app_security/presentation/security_keys.dart';
import 'package:doc_scanly/features/app_settings/presentation/settings_keys.dart';
import 'package:doc_scanly/features/app_shell/presentation/shell_keys.dart';
import 'package:doc_scanly/features/cloud_storage/presentation/cloud_storage_keys.dart';
import 'package:doc_scanly/features/document_import/presentation/import_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/library_dashboard_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/library_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/trash_keys.dart';
import 'package:doc_scanly/features/onboarding/presentation/onboarding_keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../pump.dart';
import 'robot.dart';

/// Drives the two-screen onboarding introduction.
///
/// The screens are a fixed sequence — welcome, then privacy — so [complete]
/// walks both. A flow that only wants to *get past* onboarding
/// does not use this at all: it boots with the flag already set, which is what
/// the boot helper defaults to.
class OnboardingRobot extends Robot {
  /// Creates the robot.
  const OnboardingRobot(super.tester);

  @override
  Key get screenKey => OnboardingKeys.welcomeScreen;

  /// Walks welcome → privacy, which completes onboarding.
  ///
  /// Camera permission is not part of onboarding; it is asked just in time on
  /// the scan screen.
  Future<void> complete() => step('completing onboarding', () async {
    await waitUntilVisible();
    await tap(OnboardingKeys.welcomeContinueButton);

    await waitFor(OnboardingKeys.privacyScreen);
    await tap(OnboardingKeys.privacyContinueButton);
  });

  /// Advances only as far as the privacy introduction.
  ///
  /// For a flow asserting the three privacy statements are actually shown,
  /// which the onboarding spec requires by name.
  Future<void> openPrivacyStep() => step('opening the privacy step', () async {
    await waitUntilVisible();
    await tap(OnboardingKeys.welcomeContinueButton);
    await waitFor(OnboardingKeys.privacyScreen);
  });
}

/// Drives the application lock screen.
class UnlockRobot extends Robot {
  /// Creates the robot.
  const UnlockRobot(super.tester);

  @override
  Key get screenKey => SecurityKeys.unlockScreen;

  /// Authenticates, answering the prompt through the substituted authenticator.
  ///
  /// The screen prompts on mount, so this usually only has to wait. The retry
  /// control is used when the first attempt was refused — which is the path a
  /// flow takes when it configured the authenticator to reject.
  Future<void> unlock() => step('unlocking the application', () async {
    await waitUntilVisible();
    if (has(SecurityKeys.unlockRetryButton)) {
      await tap(SecurityKeys.unlockRetryButton);
    }
  });

  /// Retries after a refused attempt.
  Future<void> retry() => step('retrying the unlock', () async {
    await tap(SecurityKeys.unlockRetryButton);
  });
}

/// Drives the tab bar that wraps the dashboard and settings.
class TabShellRobot extends Robot {
  /// Creates the robot.
  const TabShellRobot(super.tester);

  @override
  Key get screenKey => ShellKeys.tabScaffold;

  /// Switches to the dashboard destination.
  Future<void> openDashboard() => step('opening the dashboard tab', () async {
    await waitUntilVisible();
    await tap(ShellKeys.dashboardTab);
  });

  /// Switches to the settings destination.
  Future<void> openSettings() => step('opening the settings tab', () async {
    await waitUntilVisible();
    await tap(ShellKeys.settingsTab);
  });

  /// Starts a new document.
  ///
  /// Create is an action rather than a destination: it pushes the page table
  /// above the shell and leaves the previous destination selected underneath.
  Future<void> startCreation() => step('starting a new document', () async {
    await waitUntilVisible();
    await tap(ShellKeys.createTab);
  });
}

/// Drives the dashboard: recents, folders, search and the import entry point.
class DashboardRobot extends Robot {
  /// Creates the robot.
  const DashboardRobot(super.tester);

  @override
  Key get screenKey => DashboardKeys.screen;

  /// Taps [key], scrolling the dashboard to it first when it is in the list.
  ///
  /// How much of the library fits above the tab bar depends on the device, so
  /// a tile that is on screen on a tall phone is half hidden on a smaller one.
  @override
  Future<void> tap(Key key, {Duration timeout = defaultTimeout}) async {
    await _reveal(key, timeout: timeout);
    await super.tap(key, timeout: timeout);
  }

  /// Waits for [key], then scrolls the dashboard until it can be touched.
  ///
  /// Controls outside the scrolling list — the app bar, dialogs, menus — are
  /// left where they are.
  Future<void> _reveal(Key key, {Duration timeout = defaultTimeout}) async {
    await _buildFromList(key);
    await waitFor(key, timeout: timeout);
    final inList = find.descendant(
      of: find.byKey(DashboardKeys.scrollView),
      matching: find.byKey(key),
    );
    if (inList.evaluate().isEmpty) return;
    // Centred, so neither the tab bar nor the pinned toolbar covers it.
    await Scrollable.ensureVisible(tester.element(inList), alignment: 0.5);
    await tester.pump();
  }

  /// Scrolls through the library until [key] is built.
  ///
  /// The grid only builds tiles near the visible area, so waiting alone never
  /// finds a distant one. Gives up quietly if [key] is not found: it may belong
  /// to a menu or dialog still opening, which the caller then waits for.
  Future<void> _buildFromList(Key key) async {
    for (var frame = 0; frame < 10 && !has(key); frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    if (has(key) || !has(DashboardKeys.scrollView)) return;

    final position = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(DashboardKeys.scrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    final start = position.pixels;
    for (
      var offset = position.minScrollExtent;
      !has(key);
      offset += position.viewportDimension / 2
    ) {
      if (offset > position.maxScrollExtent + position.viewportDimension / 2) {
        position.jumpTo(start);
        await tester.pump();
        return;
      }
      position.jumpTo(
        offset.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
      await tester.pump();
    }
  }

  /// Waits until the dashboard has finished its initial load.
  ///
  /// Waits for the content list *or* the empty state, because an empty library
  /// is a legitimate landing state and a flow that only waited for content
  /// would hang on a fresh install.
  Future<void> waitUntilLoaded() => step('loading the dashboard', () async {
    await waitUntilVisible();
    await pumpUntilAnyOf(tester, [
      DashboardKeys.contentGrid,
      DashboardKeys.emptyState,
    ]);
  });

  /// Chooses the Dashboard thumbnail density through its visible menu.
  Future<void> chooseDisplaySize(Key option) =>
      step('changing the dashboard thumbnail size', () async {
        await waitUntilLoaded();
        await tap(DashboardKeys.displaySizeMenu);
        await tap(option);
        await tester.pump(const Duration(milliseconds: 200));
      });

  /// Number of columns used by the currently rendered library grid.
  int get gridColumnCount {
    final grid = tester.widget<SliverGrid>(
      find.byKey(DashboardKeys.contentGrid),
    );
    return (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
        .crossAxisCount;
  }

  /// Opens the document identified by [documentId].
  Future<void> openDocument(String documentId) =>
      step('opening document $documentId from the dashboard', () async {
        await waitUntilVisible();
        await tap(DashboardKeys.documentTile(documentId));
      });

  /// Enters selection mode by long-pressing [documentId].
  Future<void> selectDocument(String documentId) =>
      step('selecting document $documentId', () async {
        await waitUntilVisible();
        await _reveal(DashboardKeys.documentTile(documentId));
        await tester.longPress(
          find.byKey(DashboardKeys.documentTile(documentId)),
        );
        await tester.pump();
        await waitFor(DashboardKeys.selectionToolbar);
      });

  /// Selects every visible eligible document.
  Future<void> selectAll() => step('selecting all visible documents', () async {
    await tap(DashboardKeys.selectAll);
    await tester.pump();
  });

  /// Archives the current selection once.
  Future<void> archiveSelection() => step('archiving the selection', () async {
    await tap(DashboardKeys.bulkArchive);
    await waitUntilGone(DashboardKeys.selectionToolbar);
  });

  /// Moves the current selection to Trash after explicit confirmation.
  Future<void> trashSelection() => step('trashing the selection', () async {
    await tap(DashboardKeys.bulkTrash);
    await waitFor(DashboardKeys.bulkTrashConfirm);
    await tap(DashboardKeys.bulkTrashConfirm);
    await waitUntilGone(DashboardKeys.selectionToolbar);
  });

  /// Waits until [documentId]'s thumbnail image has actually been rendered.
  ///
  /// Stricter than [waitForDocumentThumbnail], whose frame is on screen while
  /// the render is still in flight.
  Future<void> waitForRenderedThumbnail(String documentId) =>
      step('rendering the thumbnail for $documentId', () async {
        final frame = find.byKey(LibraryKeys.documentThumbnail(documentId));
        final image = find.descendant(of: frame, matching: find.byType(Image));
        for (var attempt = 0; attempt < 300; attempt++) {
          if (image.evaluate().isNotEmpty) return;
          await tester.pump(const Duration(milliseconds: 100));
        }
        fail('The thumbnail for $documentId never rendered.');
      });

  /// Waits for [documentId]'s thumbnail, failing if a loader ever shows.
  ///
  /// Checked on every frame, because the regression this guards against is a
  /// loader that flashes for a frame or two before the cached image appears.
  Future<void> expectThumbnailWithoutLoader(String documentId) =>
      step('showing the cached thumbnail for $documentId', () async {
        final loader = find.byKey(
          LibraryKeys.documentThumbnailLoading(documentId),
        );
        final image = find.descendant(
          of: find.byKey(LibraryKeys.documentThumbnail(documentId)),
          matching: find.byType(Image),
        );
        for (var frame = 0; frame < 300; frame++) {
          expect(
            loader,
            findsNothing,
            reason: 'A cached thumbnail must not show a loader (frame $frame).',
          );
          if (image.evaluate().isNotEmpty) return;
          await tester.pump(const Duration(milliseconds: 16));
        }
        fail('The thumbnail for $documentId never appeared.');
      });

  /// Picks [folders] in the open destination sheet and confirms.
  ///
  /// An empty [folders] is the library root.
  Future<void> chooseDestination(List<String> folders) => step(
    'choosing ${folders.isEmpty ? 'Root' : folders.join('/')} as destination',
    () async {
      await waitFor(LibraryKeys.moveDestinationSheet);
      await pumpUntilAnyOf(tester, [
        LibraryKeys.moveDestinationRoot,
        LibraryKeys.moveDestinationRetry,
      ]);
      final row = folders.isEmpty
          ? LibraryKeys.moveDestinationRoot
          : LibraryKeys.moveDestination(folders.join('/'));
      await tester.ensureVisible(find.byKey(row));
      await tap(row);
      await tap(LibraryKeys.moveDestinationConfirm);
      await waitUntilGone(LibraryKeys.moveDestinationSheet);
    },
  );

  /// Moves the current selection into [folders] in one action.
  Future<void> bulkMove(List<String> folders) =>
      step('moving the selection', () async {
        await tap(DashboardKeys.bulkMove);
        await chooseDestination(folders);
        await waitUntilGone(DashboardKeys.selectionToolbar);
      });

  /// Moves the folder [name], shown in the open folder, into [folders].
  Future<void> moveFolder(String name, List<String> folders) =>
      step('moving folder $name', () async {
        await tap(DashboardKeys.folderMenu(name));
        await tap(DashboardKeys.folderMove);
        await chooseDestination(folders);
        if (find.byKey(DashboardKeys.folderMoveFailure).evaluate().isNotEmpty) {
          fail('Moving folder $name failed.');
        }
        await waitUntilGone(DashboardKeys.folderTile(name));
      });

  /// Waits for the visible document's bounded first-page preview surface.
  Future<void> waitForDocumentThumbnail(String documentId) => step(
    'loading the dashboard thumbnail for $documentId',
    () => waitFor(LibraryKeys.documentThumbnail(documentId)),
  );

  /// Creates a folder named [name].
  Future<void> createFolder(String name) =>
      step('creating folder "$name"', () async {
        await waitUntilVisible();
        await tap(DashboardKeys.createFolderButton);
        await waitFor(DashboardKeys.createFolderDialog);
        await type(DashboardKeys.createFolderField, name);
        await tap(DashboardKeys.createFolderConfirm);
        await waitUntilGone(DashboardKeys.createFolderDialog);
      });

  /// Opens the folder identified by [folderId].
  Future<void> openFolder(String folderId) =>
      step('opening folder $folderId', () async {
        await waitUntilVisible();
        await tap(DashboardKeys.folderTile(folderId));
      });

  /// Renames the folder called [name] through its menu.
  Future<void> renameFolder(String name, String newName) =>
      step('renaming folder "$name" to "$newName"', () async {
        await tap(DashboardKeys.folderMenu(name));
        await tap(DashboardKeys.folderRename);
        await waitFor(DashboardKeys.renameFolderDialog);
        await type(DashboardKeys.renameFolderField, newName);
        await tap(DashboardKeys.renameFolderConfirm);
        await waitUntilGone(DashboardKeys.renameFolderDialog);
        await waitFor(DashboardKeys.folderTile(newName));
      });

  /// Returns to the library root through the stable breadcrumb control.
  Future<void> openRoot() => step('returning to the library root', () async {
    await tap(DashboardKeys.breadcrumbRoot);
    await waitUntilLoaded();
  });

  /// Moves [name] to Trash, or cancels at the mandatory confirmation.
  Future<void> moveFolderToTrash(String name, {bool confirm = true}) => step(
    '${confirm ? 'moving' : 'not moving'} folder $name to Trash',
    () async {
      await tap(DashboardKeys.folderMenu(name));
      await tap(DashboardKeys.folderTrash);
      await waitFor(DashboardKeys.trashConfirmDialog);
      if (confirm) {
        await tap(DashboardKeys.trashConfirm);
        await waitUntilGone(DashboardKeys.trashConfirmDialog);
        final failure = find.byKey(DashboardKeys.trashMoveFailure);
        if (failure.evaluate().isNotEmpty) {
          final messages = tester
              .widgetList<Text>(
                find.descendant(of: failure, matching: find.byType(Text)),
              )
              .map((text) => text.data)
              .whereType<String>()
              .join(' ');
          fail('Moving $name to Trash failed: $messages');
        }
        await waitUntilGone(DashboardKeys.folderTile(name));
      } else {
        await tester.tap(find.text('Cancel'));
        await waitUntilGone(DashboardKeys.trashConfirmDialog);
      }
    },
  );

  /// Opens recoverable Trash from Collections.
  Future<void> openTrash() => step('opening Trash', () async {
    await tap(DashboardKeys.trashCollection);
    await waitFor(TrashKeys.screen);
  });

  /// Whether a named folder is currently visible.
  bool containsFolder(String name) => has(DashboardKeys.folderTile(name));

  /// Opens the import sources sheet.
  Future<void> openImportSheet() => step('opening the import sheet', () async {
    await waitUntilVisible();
    await tap(DashboardKeys.importPdfButton);
    await waitFor(ImportKeys.sheet);
  });

  /// Searches the library from the dashboard.
  ///
  /// The dashboard's field filters in place rather than opening a screen —
  /// there is a `/search` route, but nothing in the shell navigates to it — so
  /// this is the search a user actually performs.
  Future<void> search(String query) => step('searching for "$query"', () async {
    await waitUntilVisible();
    await type(DashboardKeys.searchField, query);
    // The query is debounced, so the wait has to outlast the debounce window
    // before the result can be believed.
    await tester.pump(const Duration(milliseconds: 600));
    await pumpUntilAnyOf(tester, [
      DashboardKeys.contentGrid,
      DashboardKeys.emptyState,
    ]);
  });

  /// Clears the query, restoring the unfiltered library.
  Future<void> clearSearch() => step('clearing the search', () async {
    await waitUntilVisible();
    await type(DashboardKeys.searchField, '');
    await tester.pump(const Duration(milliseconds: 600));
  });

  Finder get _documentTiles => find.byWidgetPredicate(
    (widget) =>
        widget.key is ValueKey<String> &&
        (widget.key! as ValueKey<String>).value.startsWith(
          '${DashboardKeys.documentTilePrefix}_',
        ),
  );

  /// Waits until at least one document row is listed.
  ///
  /// An iCloud library is indexed by reconciliation after the dashboard first
  /// renders, so its rows arrive a moment after [waitUntilLoaded].
  Future<void> waitForDocuments() =>
      step('waiting for listed documents', () async {
        await waitUntilVisible();
        await pumpUntil(tester, _documentTiles, describe: 'a document row');
      });

  /// Document identifiers currently exposed by dashboard rows.
  List<String> get visibleDocumentIds => _documentTiles
      .evaluate()
      .map(
        (element) => (element.widget.key! as ValueKey<String>).value.substring(
          DashboardKeys.documentTilePrefix.length + 1,
        ),
      )
      .toSet()
      .toList();

  /// Pulls the iCloud-backed dashboard refresh control.
  Future<void> refreshCloudLibrary() =>
      step('refreshing the iCloud library', () async {
        await waitUntilVisible();
        final indicator = tester.widget<RefreshIndicator>(
          find.byKey(CloudStorageKeys.libraryRefresh),
        );
        await indicator.onRefresh();
        await tester.pump();
      });

  /// Whether the dashboard is showing its empty state.
  bool get isEmpty => has(DashboardKeys.emptyState);
}

/// Drives recoverable Trash.
class TrashRobot extends Robot {
  /// Creates the robot.
  const TrashRobot(super.tester);

  @override
  Key get screenKey => TrashKeys.screen;

  /// Restores [trashId].
  Future<void> restore(String trashId) => step('restoring $trashId', () async {
    await tap(TrashKeys.restore(trashId));
    await tester.pump(const Duration(milliseconds: 200));
  });

  /// Permanently removes [trashId], explicitly confirming the warning.
  Future<void> purge(String trashId) =>
      step('permanently deleting $trashId', () async {
        await tap(TrashKeys.purge(trashId));
        await waitFor(TrashKeys.purgeDialog(trashId));
        await tester.tap(find.text('Delete permanently'));
        await tester.pump(const Duration(milliseconds: 200));
      });

  /// Identifiers of visible Trash rows.
  List<String> get visibleEntryIds => find
      .byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith('trash_row_'),
      )
      .evaluate()
      .map(
        (element) => (element.widget.key! as ValueKey<String>).value.substring(
          'trash_row_'.length,
        ),
      )
      .toSet()
      .toList();
}

/// Drives the import sources sheet.
class ImportRobot extends Robot {
  /// Creates the robot.
  const ImportRobot(super.tester);

  @override
  Key get screenKey => ImportKeys.sheet;

  /// Imports through the file browser, which answers with the flow's fixture.
  ///
  /// Returns once the sheet has closed, which is what the import having
  /// finished looks like to the user.
  Future<void> importFromFiles() => step('importing from files', () async {
    await waitUntilVisible();
    await tap(ImportKeys.sourceFiles);
    await waitUntilGone(ImportKeys.sheet, timeout: const Duration(seconds: 60));
  });

  /// Imports through the photo library.
  Future<void> importFromGallery() =>
      step('importing from the photo library', () async {
        await waitUntilVisible();
        await tap(ImportKeys.sourceGallery);
      });
}

/// Drives the settings screen.
class SettingsRobot extends Robot {
  /// Creates the robot.
  const SettingsRobot(super.tester);

  @override
  Key get screenKey => SettingsKeys.screen;

  /// Chooses [optionName] for the choice setting carrying [settingKey].
  ///
  /// [optionName] is the enum value's own name — `dark`, `balanced` — not its
  /// visible label, because the label is user-visible text that moves and
  /// localises while the value's name does not.
  Future<void> choose(Key settingKey, String optionName) =>
      step('choosing $optionName', () async {
        await waitUntilVisible();
        await tap(settingKey);
        await waitFor(SettingsKeys.choiceSheet);
        // The options are a lazy list that may not have built the rows below
        // the fold, so ensureVisible alone can find nothing.
        await tester.scrollUntilVisible(
          find.byKey(SettingsKeys.choiceOption(optionName)),
          300,
          scrollable: find
              .descendant(
                of: find.byKey(SettingsKeys.choiceSheet),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pump();
        await tap(SettingsKeys.choiceOption(optionName));
        await waitUntilGone(SettingsKeys.choiceSheet);
      });

  /// The PDF quality percentage the Settings row currently shows.
  ///
  /// Read from the visible "N%" label beside the title — what the user sees —
  /// rather than from the slider widget's value.
  int get shownPdfQuality {
    final label = find.descendant(
      of: find.byKey(SettingsKeys.pdfQuality),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Text && RegExp(r'^\d+%$').hasMatch(widget.data ?? ''),
      ),
    );
    final text = tester.widget<Text>(label.first).data!;
    return int.parse(text.substring(0, text.length - 1));
  }

  /// Sets the default PDF quality to [percent] by touching the slider.
  ///
  /// A Material slider jumps to wherever a touch lands, so this touches the
  /// track where [percent] should be, reads the visible label, and corrects
  /// by the remaining error — the way a person nudges a slider. Each touch
  /// ends with one write, exactly as a user's would.
  Future<void> setPdfQuality(int percent) =>
      step('setting PDF quality to $percent%', () async {
        await waitUntilVisible();
        final slider = find.byKey(SettingsKeys.pdfQualitySlider);
        await tester.scrollUntilVisible(
          slider,
          200,
          scrollable: find
              .descendant(
                of: find.byKey(SettingsKeys.screen),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        final rect = tester.getRect(slider);
        // The track is inset from the widget's edges by the thumb's overlay;
        // an approximate inset is enough because the loop corrects the rest.
        const inset = 24.0;
        final trackWidth = rect.width - 2 * inset;
        const steps = 70; // 30%…100% in 1% steps.
        var x = rect.left + inset + (percent - 30) / steps * trackWidth;
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.tapAt(Offset(x, rect.center.dy));
          await tester.pumpAndSettle();
          final error = percent - shownPdfQuality;
          if (error == 0) return;
          x += error / steps * trackWidth;
        }
        expect(shownPdfQuality, percent);
      });

  /// Verifies the Settings row shows [percent] as the default PDF quality.
  Future<void> expectPdfQuality(int percent) =>
      step('checking PDF quality is $percent%', () async {
        await waitUntilVisible();
        await waitFor(SettingsKeys.pdfQualitySlider);
        expect(shownPdfQuality, percent);
      });

  /// Opens active-camera capabilities and verifies [tierIds] are offered.
  Future<void> expectCameraResolutions(Iterable<String> tierIds) =>
      step('checking supported camera resolutions', () async {
        await waitUntilVisible();
        await tap(SettingsKeys.cameraResolution);
        await waitFor(SettingsKeys.cameraResolutionScreen);
        await waitFor(SettingsKeys.cameraResolutionOption('full'));
        for (final tierId in tierIds) {
          await waitFor(SettingsKeys.cameraResolutionOption(tierId));
        }
      });

  /// Chooses one supported camera tier and returns to the Settings list.
  Future<void> chooseCameraResolution(String tierId) =>
      step('choosing camera resolution $tierId', () async {
        await tap(SettingsKeys.cameraResolutionOption(tierId));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pageBack();
        await tester.pumpAndSettle();
        await waitUntilVisible();
      });

  /// Scrolls to the final Privacy Policy row and leaves the list at its end.
  Future<void> revealPrivacyPolicy() =>
      step('revealing the privacy policy with bottom spacing', () async {
        await waitUntilVisible();
        final list = find
            .descendant(
              of: find.byKey(SettingsKeys.screen),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(SettingsKeys.privacyPolicy),
          300,
          scrollable: list,
        );
        await tester.fling(list, const Offset(0, -300), 1000);
        await tester.pumpAndSettle();
      });

  /// Visible clearance below the final Privacy Policy row.
  double get privacyBottomClearance {
    final screenBottom = tester.getBottomLeft(find.byKey(screenKey)).dy;
    final privacyBottom = tester
        .getBottomLeft(find.byKey(SettingsKeys.privacyPolicy))
        .dy;
    return screenBottom - privacyBottom;
  }

  /// Selects the deterministic folder supplied by the platform fake.
  Future<void> chooseDefaultSaveFolder() =>
      step('choosing a default save folder', () async {
        await waitUntilVisible();
        await tap(SettingsKeys.saveLocation);
        await waitFor(SettingsKeys.saveLocationScreen);
        await tap(SettingsKeys.saveLocationChooseFolder);
        await waitUntilGone(SettingsKeys.saveLocationScreen);
      });

  /// Keeps destination prompting enabled for every export.
  Future<void> askForSaveLocationEachTime() =>
      step('asking for a save location each time', () async {
        await waitUntilVisible();
        await tap(SettingsKeys.saveLocation);
        await waitFor(SettingsKeys.saveLocationScreen);
        await tap(SettingsKeys.saveLocationAskEachTime);
        await waitUntilGone(SettingsKeys.saveLocationScreen);
      });

  /// Opens storage details and refreshes the visible summary.
  Future<void> openStorageDetails() =>
      step('opening storage details', () async {
        await waitUntilVisible();
        await tap(SettingsKeys.storageInfo);
        await waitFor(SettingsKeys.storageScreen);
        await tap(SettingsKeys.storageRefresh);
      });

  /// Returns from a pushed Settings detail screen.
  Future<void> closeDetails() => step('closing settings details', () async {
    await tester.pageBack();
    await tester.pumpAndSettle();
    await waitUntilVisible();
  });

  /// Toggles the application lock.
  ///
  /// Authentication happens inside the use case in both directions, so this
  /// goes through the substituted authenticator whichever way it is being moved.
  Future<void> toggleAppLock() => step('toggling the app lock', () async {
    await waitUntilVisible();
    await tap(SettingsKeys.biometricLock);
    // The toggle re-reads what was actually stored rather than what was asked
    // for, so the settled state arrives a frame or two later.
    await tester.pump(const Duration(milliseconds: 200));
  });

  /// Opens the About screen.
  Future<void> openAbout() => step('opening About', () async {
    await waitUntilVisible();
    await tap(SettingsKeys.about);
    await waitFor(SettingsKeys.aboutScreen);
  });

  /// Opens the iOS-only storage-location screen.
  Future<void> openStorageLocation() =>
      step('opening storage location', () async {
        await waitUntilVisible();
        await tap(SettingsKeys.storageInfo);
        await waitFor(SettingsKeys.storageScreen);
        await tap(SettingsKeys.storageManageLocation);
      });
}
