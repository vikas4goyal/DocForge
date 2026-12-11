# Spec Delta

## MODIFIED Requirements

### Requirement: Folder management
The application SHALL allow the user to create, rename and move folders inside the library folder, to move folders to recoverable Trash, to move documents between folders, and to see the recursive document count for each folder. Folders SHALL be real directories in the library folder and SHALL be visible to the operating system's file browser while active.

#### Scenario: Create a folder
- **WHEN** the user creates a folder with a non-empty name via the control with key `dashboard_create_folder_button`
- **THEN** a directory of that name is created inside the currently open folder, it appears in the dashboard with a document count of zero, and it is visible in the operating system's file browser

#### Scenario: Nested folders
- **WHEN** the user creates a folder inside a folder
- **THEN** the nested directory is created inside the parent directory and both are browsable in the dashboard and in the file browser

#### Scenario: Duplicate folder name rejected
- **WHEN** the user attempts to create a folder with a name that already exists in the same parent
- **THEN** the creation is refused with a validation message

#### Scenario: Invalid folder name rejected
- **WHEN** the folder name contains a path separator or would resolve outside the library folder
- **THEN** the creation is refused with a validation message and nothing is written

#### Scenario: Rename a folder
- **WHEN** the user selects Rename from `Key('dashboard_folder_menu_<path-token>')` with semantics “Actions for <folder>” and confirms a valid name
- **THEN** the directory is renamed, the documents it contains keep their contents, and every affected document's recorded path is updated in the same operation

#### Scenario: Move a folder into another folder
- **WHEN** the user selects `Key('dashboard_folder_move')` with semantics label “Move <folder>” from `Key('dashboard_folder_menu_<path-token>')`, chooses `Key('library_move_destination_<path-token>')` with semantics label “Move to <folder path>” in `Key('library_move_destination_sheet')`, and activates `Key('library_move_destination_confirm')`
- **THEN** the folder directory and its complete subtree move beneath the chosen folder, every descendant document and folder keeps its contents and has its recorded path updated in the same operation, the moved folder is visible at its new location in the dashboard and in the operating system's file browser, and the source and destination counts update

#### Scenario: Move a folder to the library root
- **WHEN** the user moves a nested folder and chooses `Key('library_move_destination_root')` with semantics label “Move to Root”
- **THEN** the folder and its subtree move directly beneath the library root

#### Scenario: Folder cannot move into itself or its descendants
- **WHEN** the folder move destination sheet lists destinations for a folder
- **THEN** the folder itself, every descendant of it, and its current parent are not selectable, `Key('library_move_destination_confirm')` stays disabled until an eligible destination is chosen, and no request to move a folder into itself or a descendant mutates storage

#### Scenario: Folder move name collision
- **WHEN** the chosen destination already contains a folder whose name matches the moved folder case-insensitively
- **THEN** the move is refused with a visible validation message in `Key('dashboard_folder_move_failure')`, and neither folder nor any document changes

#### Scenario: Folder move failure leaves a consistent library
- **WHEN** the platform store fails while moving a folder
- **THEN** no file is deleted, the library index matches the files actually present after the attempt, and a visible failure message with a retry option is shown

#### Scenario: Thumbnails survive a folder move
- **WHEN** a folder whose documents have cached thumbnails is moved and the dashboard displays those documents again
- **THEN** each document's thumbnail is shown from cache without rendering again and without a loading indicator

#### Scenario: Delete a folder containing documents
- **WHEN** the user selects Move to Trash from the dashboard folder action menu and confirms the recursive inventory
- **THEN** the complete folder subtree becomes one recoverable Trash entry and no child is silently lost

#### Scenario: Document counts
- **WHEN** the dashboard lists folders
- **THEN** each folder shows the number of non-archived, non-trashed documents it contains recursively, and the count updates when documents or folders move, enter Trash or are restored

#### Scenario: Folders outside the library are not reachable
- **WHEN** the user browses folders in the application
- **THEN** only the library folder and its active descendants are reachable, including as move destinations

#### Scenario: Folder move presentation variants
- **WHEN** the folder move destination sheet is shown offline in light or dark mode on a phone or tablet with long folder names, deep paths, and supported large text
- **THEN** every destination, its full path, the disabled reasons, and the confirm control remain readable, scrollable, reachable with 48dp touch targets, announced by their semantics labels, and require no network request

#### Scenario: End-to-end folder move coverage
- **WHEN** the `organise` end-to-end flow creates two folders, puts a document in the first, and moves the first folder into the second through the specified keys
- **THEN** the flow observes the first folder only inside the second folder, opens it, and finds the document there

### Requirement: Bulk document selection and lifecycle actions
Dashboard and open-folder document lists SHALL allow document-only multi-selection through long press or an explicit Select control, and SHALL provide Select all, Move, Archive, and confirmed Move to Trash actions with deterministic per-document outcomes.

#### Scenario: Enter selection with the Select control
- **WHEN** the user activates `Key('dashboard_select_button')` with semantics label “Select documents” on Dashboard or an open folder
- **THEN** selection mode starts, `Key('dashboard_selection_toolbar')` is visible, and no document is selected initially

#### Scenario: Enter selection by long press
- **WHEN** the user long-presses a document row
- **THEN** selection mode starts, that document is selected, and its semantics announce “<title>, selected”

#### Scenario: Folder remains a navigation target
- **WHEN** selection mode is active and folders are visible
- **THEN** folders are not included by `Key('dashboard_select_all')`, and a folder cannot be added to the document selection set

#### Scenario: Select all visible documents
- **WHEN** the user activates `Key('dashboard_select_all')` with semantics label “Select all documents”
- **THEN** every eligible document in the current Dashboard or folder view is selected and the toolbar announces the selected count

#### Scenario: Bulk move opens one destination review
- **WHEN** at least one document is selected and the user activates `Key('dashboard_bulk_move')` with semantics label “Move selected documents”
- **THEN** `Key('library_move_destination_sheet')` opens once for the whole selection, names the selected count, loads Root and every active folder, and does not report “no folders” while loading

#### Scenario: Confirm bulk move
- **WHEN** the user chooses an eligible destination and activates `Key('library_move_destination_confirm')`
- **THEN** each selected document moves exactly once to that destination in visible list order, the action shows bounded progress, documents that moved leave the current view when the destination differs from it, the folder counts update, and selection mode ends when every document succeeds

#### Scenario: Bulk move destination already holds a document
- **WHEN** one selected document is already in the chosen destination
- **THEN** that document is reported as succeeded without any file operation, and the others move normally

#### Scenario: Bulk move name collision
- **WHEN** the destination already contains a different file with the same name as a selected document
- **THEN** that document is not moved or overwritten and is reported as failed with a duplicate-name reason, while the other documents move

#### Scenario: Bulk move cancellation
- **WHEN** the user dismisses the destination sheet without confirming
- **THEN** no document moves and the selection is unchanged

#### Scenario: Bulk archive
- **WHEN** the user activates `Key('dashboard_bulk_archive')` with semantics label “Archive selected documents”
- **THEN** the action submits once, shows bounded progress, archives each selected document in deterministic list order, and removes successful documents from the active list

#### Scenario: Bulk trash confirmation
- **WHEN** the user activates `Key('dashboard_bulk_trash')` with semantics label “Move selected documents to Trash”
- **THEN** `Key('dashboard_bulk_trash_confirm')` names the selected count and recovery consequence before any document is moved

#### Scenario: Partial bulk failure
- **WHEN** a bulk move, archive, or Trash action succeeds for some selected documents and fails for others
- **THEN** successful documents reflect the new location or lifecycle state, failed documents remain selected, and a visible summary in `Key('dashboard_bulk_partial_failure')` names the action and reports succeeded and failed counts with a retry action

#### Scenario: Repeated bulk submission is prevented
- **WHEN** a bulk move, archive, or Trash action is running
- **THEN** all bulk submit controls are disabled and repeated taps do not start another mutation

#### Scenario: Exit selection
- **WHEN** the user activates `Key('dashboard_selection_cancel')` with semantics label “Cancel selection”
- **THEN** selection mode ends, the selection is cleared, and no lifecycle action occurs

#### Scenario: Bulk selection presentation variants
- **WHEN** selection is used offline in light or dark mode on a phone or tablet at a supported large text scale
- **THEN** selected state, counts, actions including Move, progress, and failures remain readable, reachable, unclipped, and require no network request

#### Scenario: End-to-end bulk coverage
- **WHEN** the `organise` end-to-end flow selects multiple documents in Dashboard and an open folder
- **THEN** it moves several of them into a folder in one action, archives others, and confirms moving the rest to Trash exclusively through the specified keys and visible outcomes

### Requirement: Document list presentation
Document lists SHALL present a loading state, an empty state and an error state with a retry action, SHALL load large libraries lazily, and SHALL show bounded first-page previews for visible document rows. A first-page preview, once rendered, SHALL be reused across app launches until the document's PDF content changes.

#### Scenario: Empty list
- **WHEN** a document list has no documents to show
- **THEN** an empty state with key `document_list_empty_state` is displayed with guidance appropriate to the list

#### Scenario: Loading state
- **WHEN** a document list is loading
- **THEN** a loading indicator with key `document_list_loading` is displayed

#### Scenario: Error and retry
- **WHEN** a document list fails to load
- **THEN** an error view with key `document_list_error_view` is displayed with a retry control that reloads the list

#### Scenario: Visible document thumbnail
- **WHEN** a document row becomes visible and its cached first-page preview is absent
- **THEN** the application lazily renders page 1 at thumbnail resolution, caches it privately, and displays it with key `document_thumbnail_<document-id>` and semantics label “<title> preview”

#### Scenario: Cached thumbnail reused after relaunch
- **WHEN** the application is relaunched and a document whose PDF content has not changed since its thumbnail was rendered becomes visible
- **THEN** the cached thumbnail is displayed without rendering the PDF again, without copying or downloading the PDF, and without `document_thumbnail_loading_<document-id>` ever appearing

#### Scenario: Metadata changes keep the thumbnail
- **WHEN** a document is renamed, moved, favourited, unfavourited, archived, unarchived, or restored from Trash without its PDF content changing
- **THEN** its existing cached thumbnail continues to be shown without rendering again

#### Scenario: Content changes refresh the thumbnail
- **WHEN** a document's PDF content changes through an in-app edit, compression, re-save, or an external modification detected by reconciliation
- **THEN** the next display renders a new thumbnail from the new content and never shows the previous version's thumbnail

#### Scenario: Reclaimed thumbnail cache
- **WHEN** a cached thumbnail file is missing because the operating system or the user removed it
- **THEN** the row shows the bounded loading state, renders the thumbnail again, and caches it, without an error

#### Scenario: Stale thumbnails are reclaimed
- **WHEN** a document's content has changed or the cache holds thumbnails keyed by an earlier fingerprint format
- **THEN** the obsolete thumbnail files are deleted in the background without blocking the list

#### Scenario: Thumbnail loading or failure
- **WHEN** a first-page preview is loading or cannot be rendered from a missing, corrupt, protected-without-password, or unreadable PDF
- **THEN** the row remains usable and shows a bounded loading state or stable PDF placeholder without crashing

#### Scenario: Protected list thumbnail
- **WHEN** a protected document has a valid password stored for its document identifier
- **THEN** thumbnail rendering reads that password from secure storage without persisting or displaying it elsewhere

#### Scenario: Offline cached thumbnails
- **WHEN** the device is offline and an iCloud-backed document's thumbnail is already cached
- **THEN** the thumbnail is displayed from cache without attempting a download

#### Scenario: Large library performance
- **WHEN** the library contains several thousand documents
- **THEN** the list loads incrementally, requests thumbnails only for lazily built rows near the visible viewport, scrolls smoothly, and does not retain full-resolution page images

#### Scenario: End-to-end thumbnail reuse coverage
- **WHEN** the `browse_and_view` end-to-end flow saves a document, observes `document_thumbnail_<document-id>`, and relaunches the composed application with the same storage
- **THEN** it observes `document_thumbnail_<document-id>` again and never observes `document_thumbnail_loading_<document-id>` for that document
