/// Tier 1 — the previews for every widget this change keyed or relabelled.
///
/// Adding a key or a semantics label changes the widget tree, and a preview is
/// the one place several of these widgets are built in their loading, empty and
/// error states at all. `flutter widget-preview start` renders them for a human
/// to look at; this pumps the same functions so a preview that stops *building*
/// fails in CI rather than the next time someone happens to open the previewer.
///
/// It asserts that each preview builds and paints without throwing. It
/// deliberately asserts nothing about appearance — that is what the goldens are
/// for, and duplicating them here would mean two things to re-record.
library;

import 'package:doc_scanly/core/previews/preview_scaffold.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/theme/design_tokens_previews.dart';
import 'package:doc_scanly/core/widgets/paper_sheet_previews.dart';
import 'package:doc_scanly/features/app_settings/presentation/settings_previews.dart';
import 'package:doc_scanly/features/app_shell/presentation/shell_previews.dart';
import 'package:doc_scanly/features/cloud_storage/presentation/cloud_migration_gate_previews.dart';
import 'package:doc_scanly/features/cloud_storage/presentation/cloud_storage_previews.dart';
import 'package:doc_scanly/features/document_creation/presentation/creation_previews.dart';
import 'package:doc_scanly/features/document_library/presentation/library_previews.dart';
import 'package:doc_scanly/features/document_scanning/presentation/scan_previews.dart';
import 'package:doc_scanly/features/document_viewer/presentation/viewer_previews.dart';
import 'package:doc_scanly/features/image_enhancement/presentation/enhancement_previews.dart'
    as enhance;
import 'package:doc_scanly/features/onboarding/presentation/screens/onboarding_previews.dart';
import 'package:doc_scanly/features/pdf_editing/presentation/compress_pdf_previews.dart'
    as compress;
import 'package:doc_scanly/features/pdf_editing/presentation/pdf_edit_previews.dart'
    as edit;
import 'package:doc_scanly/features/pdf_generation/presentation/save_pdf_previews.dart'
    as save_pdf;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  /// Pumps [build] and fails if it throws while building or painting.
  ///
  /// Wrapped in a MaterialApp and [previewSurface] because a preview supplies
  /// neither: directionality, theming and the media query come from the
  /// previewer, and several previews declare `wrapper: previewSurface` on the
  /// annotation rather than calling it in the body, which only the previewer
  /// applies. This stands in for that host.
  Future<void> rendersCleanly(
    WidgetTester tester,
    Widget Function() build,
  ) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: previewSurface(build())),
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
  }

  group('library previews still render', () {
    // FolderTile gained keys on its action menu, and the folder detail screen
    // gained a key and a semantics label of its own.
    for (final entry in <String, Widget Function()>{
      'folderTileDefault': folderTileDefault,
      'folderTileEmpty': folderTileEmpty,
      'folderTileDark': folderTileDark,
      'documentCardDefault': documentCardDefault,
      'documentCardDark': documentCardDark,
      'documentCardCloudRemote': documentCardCloudRemote,
      'documentCardCloudDownloading': documentCardCloudDownloading,
      'documentCardCloudAvailable': documentCardCloudAvailable,
      'documentCardCloudFailed': documentCardCloudFailed,
      'documentThumbnailLoading': documentThumbnailLoading,
      'documentThumbnailFallback': documentThumbnailFallback,
      'documentThumbnailCached': documentThumbnailCached,
      'documentThumbnailEmpty': documentThumbnailEmpty,
      'documentThumbnailProtected': documentThumbnailProtected,
      'documentThumbnailLongContent': documentThumbnailLongContent,
      'dashboardSelectingPhoneLight': dashboardSelectingPhoneLight,
      'dashboardSelectingPhoneDark': dashboardSelectingPhoneDark,
      'dashboardSelectingTabletLight': dashboardSelectingTabletLight,
      'dashboardSelectingTabletDark': dashboardSelectingTabletDark,
      'dashboardMovePartialFailure': dashboardMovePartialFailure,
      'moveDestinationSheetDefault': moveDestinationSheetDefault,
      'moveDestinationSheetLoading': moveDestinationSheetLoading,
      'moveDestinationSheetEmpty': moveDestinationSheetEmpty,
      'moveDestinationSheetError': moveDestinationSheetError,
      'moveDestinationSheetLongContent': moveDestinationSheetLongContent,
      'moveDestinationSheetPhoneDark': moveDestinationSheetPhoneDark,
      'moveDestinationSheetTabletLight': moveDestinationSheetTabletLight,
      'moveDestinationSheetTabletDark': moveDestinationSheetTabletDark,
      'documentListReady': documentListReady,
      'documentListEmpty': documentListEmpty,
      'documentListError': documentListError,
      'documentListDark': documentListDark,
      'documentListTablet': documentListTablet,
      'documentDetailReady': documentDetailReady,
      'documentDetailError': documentDetailError,
      'documentDetailLongTitle': documentDetailLongTitle,
      'documentDetailProtected': documentDetailProtected,
      'documentDetailCloud': documentDetailCloud,
      'documentDetailLargeText': documentDetailLargeText,
      'documentDetailDark': documentDetailDark,
      'documentDetailTablet': documentDetailTablet,
      'folderListReady': folderListReady,
      'folderListEmpty': folderListEmpty,
      'folderListError': folderListError,
      'dashboardDefault': dashboardDefault,
      'dashboardEmpty': dashboardEmpty,
      'dashboardError': dashboardError,
      'dashboardPhoneDark': dashboardPhoneDark,
      'dashboardTabletLight': dashboardTabletLight,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });

  group('viewer previews still render', () {
    for (final entry in <String, Widget Function()>{
      'viewerDefault': viewerDefault,
      'viewerFavourite': viewerFavourite,
      'viewerFavouriteWorking': viewerFavouriteWorking,
      'viewerActionFailure': viewerActionFailure,
      'viewerUnavailable': viewerUnavailable,
      'viewerLoading': viewerLoading,
      'viewerLocked': viewerLocked,
      'viewerError': viewerError,
      'viewerLongContent': viewerLongContent,
      'viewerLargeText': viewerLargeText,
      'viewerPhoneDark': viewerPhoneDark,
      'viewerTabletLight': viewerTabletLight,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });

  group('capture resolution previews still render', () {
    // The capture status now reports the size the camera actually delivered.
    for (final entry in <String, Widget Function()>{
      'captureReady': captureReady,
      'captureFullResolution': captureFullResolution,
      'captureLowerResolution': captureLowerResolution,
      'captureAtRequestedTier': captureAtRequestedTier,
      'captureBelowTier': captureBelowTier,
      'captureBelowTierDarkLargeText': captureBelowTierDarkLargeText,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });

  group('settings previews still render', () {
    // Every tile's semantics label moved into SettingsSemantics, and the choice
    // sheet's options gained keys.
    for (final entry in <String, Widget Function()>{
      'settingsDefault': settingsDefault,
      'settingsLoading': settingsLoading,
      'settingsError': settingsError,
      'settingsPhoneDark': settingsPhoneDark,
      'settingsTabletLight': settingsTabletLight,
      'settingsICloudStorage': settingsICloudStorage,
      'aboutDefault': aboutDefault,
      'privacyDefault': privacyDefault,
      'choiceTileDefault': choiceTileDefault,
      'choiceTileWithPreview': choiceTileWithPreview,
      'valueTileDefault': valueTileDefault,
      'valueTileEmpty': valueTileEmpty,
      'switchTileDefault': switchTileDefault,
      'switchTileOn': switchTileOn,
      'switchTileDisabled': switchTileDisabled,
      'namingPreviewDefault': namingPreviewDefault,
      // The PDF-quality slider replaced its 71-option choice sheet.
      'settingsEmpty': settingsEmpty,
      'settingsLongContent': settingsLongContent,
      'settingsPhoneLight': settingsPhoneLight,
      'settingsTabletDark': settingsTabletDark,
      'settingsPdfQualityDragging': settingsPdfQualityDragging,
      'sliderTileDefault': sliderTileDefault,
      'sliderTileDragging': sliderTileDragging,
      'sliderTileMinimum': sliderTileMinimum,
      'sliderTileMaximum': sliderTileMaximum,
      'sliderTileLoading': sliderTileLoading,
      'sliderTileError': sliderTileError,
      'sliderTileLongContent': sliderTileLongContent,
      'sliderTileLight': sliderTileLight,
      'sliderTileDark': sliderTileDark,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });

  group('iOS onboarding privacy previews render', () {
    for (final entry in <String, Widget Function()>{
      'onboardingPrivacyICloud': onboardingPrivacyICloud,
      'onboardingPrivacyICloudTabletDark': onboardingPrivacyICloudTabletDark,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });

  group('iOS cloud-storage previews render', () {
    for (final entry in <String, Widget Function()>{
      'storageLocationDefault': storageLocationDefault,
      'storageLocationICloud': storageLocationICloud,
      'storageLocationICloudDark': storageLocationICloudDark,
      'storageLocationICloudTablet': storageLocationICloudTablet,
      'storageLocationSignedOut': storageLocationSignedOut,
      'storageLocationDisabled': storageLocationDisabled,
      'storageLocationRestricted': storageLocationRestricted,
      'storageLocationTemporarilyUnavailable':
          storageLocationTemporarilyUnavailable,
      'storageLocationMoveNow': storageLocationMoveNow,
      'storageLocationMoveNowTabletDark': storageLocationMoveNowTabletDark,
      'storageLocationLoading': storageLocationLoading,
      'storageLocationLoadingDark': storageLocationLoadingDark,
      'storageLocationEmpty': storageLocationEmpty,
      'storageLocationUnavailable': storageLocationUnavailable,
      'storageLocationUnavailableTabletDark':
          storageLocationUnavailableTabletDark,
      'storageLocationError': storageLocationError,
      'storageLocationErrorTabletDark': storageLocationErrorTabletDark,
      'storageLocationLongContent': storageLocationLongContent,
      'storageLocationLongContentTabletDark':
          storageLocationLongContentTabletDark,
      'migrationGatePreparing': migrationGatePreparing,
      'migrationGatePreparingTabletDark': migrationGatePreparingTabletDark,
      'migrationGateCopying': migrationGateCopying,
      'migrationGateCopyingTabletDark': migrationGateCopyingTabletDark,
      'migrationGateVerifying': migrationGateVerifying,
      'migrationGateVerifyingTabletDark': migrationGateVerifyingTabletDark,
      'migrationGateCompleted': migrationGateCompleted,
      'migrationGateCompletedTabletDark': migrationGateCompletedTabletDark,
      'migrationGateFailed': migrationGateFailed,
      'migrationGateFailedTabletDark': migrationGateFailedTabletDark,
      'migrationGateCopyingDark': migrationGateCopyingDark,
      'migrationGateCompletedTablet': migrationGateCompletedTablet,
      'migrationGateLongContent': migrationGateLongContent,
      'migrationGateLongContentTabletDark': migrationGateLongContentTabletDark,
      'migrationGateDefault': migrationGateDefault,
      'migrationGateEmpty': migrationGateEmpty,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });

  group('creation previews still render', () {
    // The page row's labels moved into CreationSemantics, and the save dialog's
    // buttons gained semantics wrappers.
    for (final entry in <String, Widget Function()>{
      'pageTableDefault': pageTableDefault,
      'pageTableEmpty': pageTableEmpty,
      'pageTableError': pageTableError,
      'pageTablePhoneDark': pageTablePhoneDark,
      'pageTableTabletLight': pageTableTabletLight,
      'rowDefault': rowDefault,
      'rowEdited': rowEdited,
      'rowLongContent': rowLongContent,
      'saveDefault': saveDefault,
      'saveEmptyName': saveEmptyName,
      'savePasswordOn': savePasswordOn,
      'savePasswordMismatch': savePasswordMismatch,
      'saveError': saveError,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });

  group('shell previews still render', () {
    // The tab bar's labels moved into ShellSemantics.
    for (final entry in <String, Widget Function()>{
      'shellDefault': shellDefault,
      'shellSettings': shellSettings,
      'shellDark': shellDark,
      'shellTablet': shellTablet,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });

  group('core design previews render', () {
    for (final entry in <String, Widget Function()>{
      'designTokensPhoneLight': designTokensPhoneLight,
      'designTokensPhoneDark': designTokensPhoneDark,
      'designTokensTabletLight': designTokensTabletLight,
      'designTokensTabletDark': designTokensTabletDark,
      'paperSheetDefault': paperSheetDefault,
      'paperSheetEmpty': paperSheetEmpty,
      'designTokensLargeText': designTokensLargeText,
      'designTokensLoading': designTokensLoading,
      'designTokensEmpty': designTokensEmpty,
      'designTokensError': designTokensError,
      'paperSheetLoading': paperSheetLoading,
      'paperSheetProtected': paperSheetProtected,
      'paperSheetError': paperSheetError,
      'sectionHeaderLongTitle': sectionHeaderLongTitle,
      'sectionHeaderDark': sectionHeaderDark,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });

  group('enhance previews render', () {
    for (final entry in <String, Widget Function()>{
      'enhance.enhanceDefault': enhance.enhanceDefault,
      'enhance.enhanceFilterApplied': enhance.enhanceFilterApplied,
      'enhance.enhanceAdjustments': enhance.enhanceAdjustments,
      'enhance.enhanceLoading': enhance.enhanceLoading,
      'enhance.enhanceError': enhance.enhanceError,
      'enhance.enhanceStorageFull': enhance.enhanceStorageFull,
      'enhance.enhancePhoneLight': enhance.enhancePhoneLight,
      'enhance.enhancePhoneDark': enhance.enhancePhoneDark,
      'enhance.enhanceTabletLight': enhance.enhanceTabletLight,
      'enhance.enhanceTabletDark': enhance.enhanceTabletDark,
      'enhance.enhanceErrorDark': enhance.enhanceErrorDark,
      'enhance.enhanceLargeText': enhance.enhanceLargeText,
      'enhance.filterChipDefault': enhance.filterChipDefault,
      'enhance.filterChipSelected': enhance.filterChipSelected,
      'enhance.filterChipDisabled': enhance.filterChipDisabled,
      'enhance.filterChipLongContent': enhance.filterChipLongContent,
      'enhance.adjustmentSliderDefault': enhance.adjustmentSliderDefault,
      'enhance.adjustmentSliderRange': enhance.adjustmentSliderRange,
      'enhance.adjustmentSliderOneSided': enhance.adjustmentSliderOneSided,
      'enhance.adjustmentSliderDisabled': enhance.adjustmentSliderDisabled,
      'enhance.adjustmentSliderLongContent':
          enhance.adjustmentSliderLongContent,
      'enhance.enhancementPreviewEmpty': enhance.enhancementPreviewEmpty,
      'enhance.enhancementPreviewDefault': enhance.enhancementPreviewDefault,
      'enhance.enhancementPreviewRendering':
          enhance.enhancementPreviewRendering,
      'enhance.enhancementPreviewDark': enhance.enhancementPreviewDark,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });

  group('compress previews render', () {
    for (final entry in <String, Widget Function()>{
      'compress.compressPdfDefault': compress.compressPdfDefault,
      'compress.compressPdfLow': compress.compressPdfLow,
      'compress.compressPdfFull': compress.compressPdfFull,
      'compress.compressPdfMixed': compress.compressPdfMixed,
      'compress.compressPdfCalculating': compress.compressPdfCalculating,
      'compress.compressPdfError': compress.compressPdfError,
      'compress.compressPdfEmpty': compress.compressPdfEmpty,
      'compress.compressPdfLongContent': compress.compressPdfLongContent,
      'compress.compressPdfPhoneDark': compress.compressPdfPhoneDark,
      'compress.compressPdfTabletLight': compress.compressPdfTabletLight,
      'compress.compressPageDialog': compress.compressPageDialog,
      'compress.compressPassThroughDialog': compress.compressPassThroughDialog,
      'compress.compressDestinationDialog': compress.compressDestinationDialog,
      'compress.compressNoBenefitDialog': compress.compressNoBenefitDialog,
      'compress.compressProgressDialog': compress.compressProgressDialog,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });

  group('edit previews render', () {
    for (final entry in <String, Widget Function()>{
      'edit.editorDefault': edit.editorDefault,
      'edit.editorLoading': edit.editorLoading,
      'edit.editorEmpty': edit.editorEmpty,
      'edit.editorError': edit.editorError,
      'edit.editorWorking': edit.editorWorking,
      'edit.editorSelected': edit.editorSelected,
      'edit.editorLongContent': edit.editorLongContent,
      'edit.editorProtected': edit.editorProtected,
      'edit.editorPhoneLight': edit.editorPhoneLight,
      'edit.editorPhoneDark': edit.editorPhoneDark,
      'edit.editorTabletLight': edit.editorTabletLight,
      'edit.editorTabletDark': edit.editorTabletDark,
      'edit.pageTileDefault': edit.pageTileDefault,
      'edit.pageTileSelected': edit.pageTileSelected,
      'edit.pageTileSelectedDark': edit.pageTileSelectedDark,
      'edit.pageTileDisabled': edit.pageTileDisabled,
      'edit.pageTileLongContent': edit.pageTileLongContent,
      'edit.watermarkDefault': edit.watermarkDefault,
      'edit.watermarkDefaultDark': edit.watermarkDefaultDark,
      'edit.watermarkEmpty': edit.watermarkEmpty,
      'edit.watermarkLongContent': edit.watermarkLongContent,
      'edit.metadataDefault': edit.metadataDefault,
      'edit.metadataProtected': edit.metadataProtected,
      'edit.metadataLongContent': edit.metadataLongContent,
      'edit.mergeOrderDefault': edit.mergeOrderDefault,
      'edit.mergeOrderEmpty': edit.mergeOrderEmpty,
      'edit.mergeOrderLongContent': edit.mergeOrderLongContent,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });

  group('save_pdf previews render', () {
    for (final entry in <String, Widget Function()>{
      'save_pdf.savePdfDefault': save_pdf.savePdfDefault,
      'save_pdf.savePdfLow': save_pdf.savePdfLow,
      'save_pdf.savePdfFull': save_pdf.savePdfFull,
      'save_pdf.savePdfCalculating': save_pdf.savePdfCalculating,
      'save_pdf.savePdfError': save_pdf.savePdfError,
      'save_pdf.savePdfOverrides': save_pdf.savePdfOverrides,
      'save_pdf.savePdfProtected': save_pdf.savePdfProtected,
      'save_pdf.savePdfLongContent': save_pdf.savePdfLongContent,
      'save_pdf.savePdfEmpty': save_pdf.savePdfEmpty,
      'save_pdf.savePdfOverridesTabletDark':
          save_pdf.savePdfOverridesTabletDark,
      'save_pdf.savePdfPhoneDark': save_pdf.savePdfPhoneDark,
      'save_pdf.savePdfTabletLight': save_pdf.savePdfTabletLight,
      'save_pdf.savePdfPageDialog': save_pdf.savePdfPageDialog,
      'save_pdf.savePdfPasswordDialog': save_pdf.savePdfPasswordDialog,
      'save_pdf.savePdfProgressDialog': save_pdf.savePdfProgressDialog,
      'save_pdf.temporaryPdfPreview': save_pdf.temporaryPdfPreview,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });

  group('UI refresh previews render', () {
    for (final entry in <String, Widget Function()>{
      'rowPhoneDark': rowPhoneDark,
      'rowTabletLight': rowTabletLight,
      'savePhoneDark': savePhoneDark,
      'saveTabletLight': saveTabletLight,
      'documentListLargeText': documentListLargeText,
      'folderListLongContent': folderListLongContent,
      'folderListLargeText': folderListLargeText,
      'folderDetailReady': folderDetailReady,
      'folderDetailLoading': folderDetailLoading,
      'folderDetailEmpty': folderDetailEmpty,
      'folderDetailError': folderDetailError,
      'folderDetailLongContentDark': folderDetailLongContentDark,
      'folderDetailTablet': folderDetailTablet,
      'dashboardLargeText': dashboardLargeText,
      'trashPhoneDark': trashPhoneDark,
      'trashTabletLight': trashTabletLight,
      'trashLongContent': trashLongContent,
      'trashLargeText': trashLargeText,
      'captureReadyDark': captureReadyDark,
      'captureTabletDark': captureTabletDark,
      'captureCameraErrorDark': captureCameraErrorDark,
      'reviewTabletDark': reviewTabletDark,
      'reviewEmptyDark': reviewEmptyDark,
      'cropTabletDark': cropTabletDark,
      'cropLargeText': cropLargeText,
      'cropWorking': cropWorking,
      'shellIosPhoneDark': shellIosPhoneDark,
      'shellIosTablet': shellIosTablet,
      'shellAndroidPhoneSettingsDark': shellAndroidPhoneSettingsDark,
      'shellMaxTextScale': shellMaxTextScale,
      'settingsMaxTextScale': settingsMaxTextScale,
      'settingsGroupLight': settingsGroupLight,
      'settingsGroupDark': settingsGroupDark,
    }.entries) {
      testWidgets(entry.key, (tester) => rendersCleanly(tester, entry.value));
    }
  });
}
