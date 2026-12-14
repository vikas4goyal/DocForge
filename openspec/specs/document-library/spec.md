# document-library Specification

## Purpose

Define the library: what a document record carries, how folders are managed as real directories in the library folder, how external PDFs are brought in by copying, the lifecycle operations and favourites the user can apply to a document, how document lists present themselves, and the rule that every library operation acts on the file identified by the document's library-relative path so that the index and the folder contents can never disagree.
## Requirements

### Requirement: Document record
Every document SHALL carry a title, creation date, modified date, number of pages, file size, folder path relative to the library root, favourite status, archive status and whether it is password protected.

#### Scenario: Record created on save
- **WHEN** a document is saved
- **THEN** its record contains a title, creation date, modified date, page count, file size, the folder path relative to the library root, favourite status, archive status and protection status

#### Scenario: No absolute path persisted
- **WHEN** a document record is written
- **THEN** it stores a folder-relative path and a file name, and no absolute device path

#### Scenario: Modified date maintained
- **WHEN** any operation changes a document's content or metadata
- **THEN** its modified date is updated and its creation date is unchanged

#### Scenario: Metadata displayed
- **WHEN** the document detail screen with key `document_detail_screen` is displayed
- **THEN** the title, creation date, modified date, page count, file size and folder path are all shown

#### Scenario: Title follows the file name
- **WHEN** a document's file is renamed inside or outside the application
- **THEN** the document's title matches the file name

### Requirement: Folder management
The application SHALL allow the user to create, rename and move folders inside the library folder to recoverable Trash, move documents between them, and see the recursive document count for each folder. Folders SHALL be real directories in the library folder and SHALL be visible to the operating system's file browser while active.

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

#### Scenario: Delete a folder containing documents
- **WHEN** the user selects Move to Trash from the dashboard folder action menu and confirms the recursive inventory
- **THEN** the complete folder subtree becomes one recoverable Trash entry and no child is silently lost

#### Scenario: Document counts
- **WHEN** the dashboard lists folders
- **THEN** each folder shows the number of non-archived, non-trashed documents it contains recursively, and the count updates when documents move, enter Trash or are restored

#### Scenario: Folders outside the library are not reachable
- **WHEN** the user browses folders in the application
- **THEN** only the library folder and its active descendants are reachable

### Requirement: Importing an external PDF into the library
The application SHALL allow the user to bring a PDF from anywhere on the device into the library by copying it into the currently open folder, and SHALL NOT modify any file outside the library folder.

#### Scenario: Import action present
- **WHEN** the dashboard is displayed
- **THEN** an import-PDF action with key `dashboard_import_pdf_button` is present

#### Scenario: Import copies into the open folder
- **WHEN** the user chooses a PDF from the system file picker while a folder is open
- **THEN** the file is copied into that folder, a document record is created with the correct page count and file size, and the document appears in the list

#### Scenario: Source is left untouched
- **WHEN** a PDF has been imported
- **THEN** the file the user selected is unchanged and is not deleted

#### Scenario: Imported document is editable
- **WHEN** the user opens an imported document
- **THEN** it can be viewed, edited, shared and deleted exactly like a document the application created

#### Scenario: Opened from another application
- **WHEN** another application sends a PDF to DocScanly through the share sheet or an "Open in" action
- **THEN** the file is copied into the library using the same import path and is then opened

#### Scenario: Name collision on import
- **WHEN** the imported file's name matches a document already in the target folder
- **THEN** the user is asked whether to replace it or keep both, and nothing is overwritten without that confirmation

#### Scenario: Password-protected import
- **WHEN** the imported PDF is password protected
- **THEN** the import succeeds, the document is marked as protected, and the password is requested when it is opened

#### Scenario: Import failure
- **WHEN** the file cannot be read or is not a valid PDF
- **THEN** an error message explains what went wrong, nothing is added to the library, and no partial file is left in the folder

### Requirement: Documents are addressed by library path
Every library and Trash operation SHALL act on the file identified by its library-relative active or reserved payload path, so that active lists, Trash manifests and storage contents cannot disagree.

#### Scenario: Rename moves the file
- **WHEN** the user renames a document in the application
- **THEN** the file in the library folder is renamed to match

#### Scenario: Move to Trash hides the public file
- **WHEN** the user moves a document to Trash
- **THEN** its bytes move to the reserved payload path, its original path is retained in the Trash manifest, and it no longer appears in active public-folder browsing

#### Scenario: Permanent removal deletes all data
- **WHEN** the user permanently deletes a Trash entry
- **THEN** its payload is removed along with thumbnails, pages and credentials

#### Scenario: Delete removes the file
- **WHEN** the user permanently deletes a document from Trash
- **THEN** the file is removed from the reserved payload, along with its thumbnails

#### Scenario: Duplicate creates a second file
- **WHEN** the user duplicates a document
- **THEN** a second file is created in the same folder with a distinct name, and both are listed

#### Scenario: Archive does not hide the file
- **WHEN** the user archives a document
- **THEN** the document is excluded from the main lists but its file remains in the folder where the user put it and no Trash entry is created

#### Scenario: Refreshing the library keeps archived documents archived
- **WHEN** the library index is brought in step with the folder while an archived document's file is in it
- **THEN** the archived document keeps its single record and archive status, and no second, active document is created for the same file

### Requirement: Document lifecycle operations
The application SHALL allow the user to rename, move, duplicate, archive, restore from Archive, move to Trash, restore from Trash and permanently remove documents.

#### Scenario: Rename
- **WHEN** the user renames a document via the control with key `document_rename_button` and confirms a non-empty name
- **THEN** the title is updated in the library and the modified date is updated

#### Scenario: Empty name rejected
- **WHEN** the user attempts to confirm an empty or whitespace-only name
- **THEN** the confirmation is refused with a validation message and the existing title is retained

#### Scenario: Move to a folder
- **WHEN** the user moves a document to a folder via the control with key `document_move_button`
- **THEN** the document's folder assignment changes, it appears in the destination folder, and the document counts of both folders update

#### Scenario: Duplicate
- **WHEN** the user duplicates a document
- **THEN** a new independent document is created with its own identifier, its own copy of the file, and a distinguishable title

#### Scenario: Archive
- **WHEN** the user archives a document via the control with key `document_archive_button`
- **THEN** the document is excluded from recent documents and the main document list, and appears in the archive

#### Scenario: Restore
- **WHEN** the user restores an archived document via the control with key `document_restore_button`
- **THEN** the document returns to active lists at its unchanged public path

#### Scenario: Delete
- **WHEN** the user deletes a document through `Key('document_move_to_trash_button')`
- **THEN** the document is excluded from active and Archive views and is recoverable from Trash for up to 30 days

#### Scenario: Restore from Trash
- **WHEN** the user restores a trashed document
- **THEN** its identity, metadata, content and protection return at a collision-safe active path

#### Scenario: Permanent removal
- **WHEN** the user permanently removes a document from Trash and confirms in the dialog with key `trash_permanent_delete_dialog`
- **THEN** the record, PDF payload, page records, derived images and password are deleted, and storage usage decreases accordingly

#### Scenario: Destructive actions require confirmation
- **WHEN** the user initiates moving non-empty content to Trash, Empty Trash or permanent removal
- **THEN** a confirmation names the affected content and recovery consequence before the operation proceeds

### Requirement: Favourites
The application SHALL allow a document to be marked and unmarked as a favourite from Viewer and Detail, and SHALL provide a favourites view.

#### Scenario: Marking a favourite from Viewer
- **WHEN** the user activates `Key('viewer_favourite_button')` with semantics `Add <title> to favourites`
- **THEN** the document's favourite status is persisted, the control becomes a filled star with semantics `Remove <title> from favourites`, and the PDF remains on the current page

#### Scenario: Removing a favourite from Viewer
- **WHEN** the user activates `Key('viewer_favourite_button')` with semantics `Remove <title> from favourites`
- **THEN** the favourite status is removed persistently, the control becomes an outlined star with add semantics, and the PDF remains on the current page

#### Scenario: Marking a favourite from Detail
- **WHEN** the user activates `Key('document_favourite_toggle')`
- **THEN** the document's favourite status is toggled, persists across launches, and the control reflects the new state to screen readers

#### Scenario: Favourite mutation failure
- **WHEN** a favourite mutation fails
- **THEN** the previous persisted state and icon remain in effect, a human-readable nonfatal message is presented, and the readable document stays open

#### Scenario: Favourites view
- **WHEN** the user opens the favourites view
- **THEN** exactly the documents marked as favourite and not archived are listed

### Requirement: Document list presentation
Document lists SHALL present a loading state, an empty state and an error state with a retry action, SHALL load large libraries lazily, and SHALL show bounded first-page previews for visible document rows.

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

#### Scenario: Thumbnail loading or failure
- **WHEN** a first-page preview is loading or cannot be rendered from a missing, corrupt, protected-without-password, or unreadable PDF
- **THEN** the row remains usable and shows a bounded loading state or stable PDF placeholder without crashing

#### Scenario: Protected list thumbnail
- **WHEN** a protected document has a valid password stored for its document identifier
- **THEN** thumbnail rendering reads that password from secure storage without persisting or displaying it elsewhere

#### Scenario: Large library performance
- **WHEN** the library contains several thousand documents
- **THEN** the list loads incrementally, requests thumbnails only for lazily built rows near the visible viewport, scrolls smoothly, and does not retain full-resolution page images

### Requirement: Compact dashboard discovery
The library dashboard SHALL present quick access and recent documents without permanently reducing the document-list viewport.

#### Scenario: One-row Recent lane
- **WHEN** the root dashboard has recently modified documents
- **THEN** at most five documents appear in exactly one non-wrapping horizontal lane with key `dashboard_recents`

#### Scenario: Compact Recent document
- **WHEN** a Recent document tile with key `dashboard_recent_<document-id>` is visible
- **THEN** it presents a small first-page thumbnail beside an ellipsized title and exposes the document metadata as button semantics

#### Scenario: Dashboard content scrolls together
- **WHEN** the root dashboard content exceeds the available phone or tablet viewport
- **THEN** search, collections, Recent, folders, documents, and storage content participate in one vertical scroll surface so the library can reclaim the viewport

#### Scenario: Root breadcrumb is omitted
- **WHEN** the dashboard displays the library root
- **THEN** `dashboard_breadcrumb` is absent because the `DocScanly` app-bar title already identifies the location

#### Scenario: Nested breadcrumb remains available
- **WHEN** the dashboard displays a nested folder
- **THEN** `dashboard_breadcrumb` identifies the current path and allows navigation to its ancestors

#### Scenario: Dashboard presentation variants
- **WHEN** the dashboard is used offline in light or dark mode on a phone or tablet, including at supported large text scales
- **THEN** its one-row Recent lane, collections, and content remain readable, scrollable, unclipped, and require no network access

#### Scenario: End-to-end dashboard coverage
- **WHEN** the `browse_and_view` end-to-end flow displays a saved document on the dashboard
- **THEN** it observes `document_thumbnail_<document-id>` and opens the same document directly in `viewer_screen`

### Requirement: Library accessibility, theming, layout and offline behaviour
Library and folder screens SHALL support screen readers, dark mode, phone and tablet layouts, and SHALL operate without network connectivity.

#### Scenario: Screen reader on a document row
- **WHEN** a screen reader traverses a document row with key `document_list_item`
- **THEN** it announces the document title, page count, modified date and favourite status, and each action control exposes a descriptive label

#### Scenario: Dark mode and tablet list
- **WHEN** a document list is displayed in dark mode on a tablet-width viewport
- **THEN** it uses the dark colour scheme and presents a multi-column layout without clipping or overflow

#### Scenario: Library offline
- **WHEN** the device has no network connection
- **THEN** every library and folder operation completes successfully against local storage with no network request

### Requirement: Document detail reading and page previews
The document detail screen SHALL present document metadata, favourite status, and lifecycle actions without presenting a redundant reading action or enumerating, rasterizing, or caching document-page previews.

#### Scenario: Metadata-focused Detail
- **WHEN** an active document Detail screen with `Key('document_detail_screen')` is ready
- **THEN** it displays title, creation date, modified date, page count, file size, folder/cloud status where applicable, `Key('document_favourite_toggle')`, and the lifecycle overflow actions

#### Scenario: Detail has no redundant Open action
- **WHEN** Detail is opened from Viewer or through a deep link
- **THEN** no `Key('document_open_button')` is present because document reading is owned by Viewer

#### Scenario: Detail performs no page-preview work
- **WHEN** Detail opens a document containing one page or hundreds of pages
- **THEN** it does not enumerate page handles, call page materialisation, build a page strip, or create any `page_thumbnail_<page-id>` cache entry

#### Scenario: Compact long title
- **WHEN** Detail displays a long document title on a phone or at a supported large text scale
- **THEN** the app-bar and body title use compact bounded typography, expose the complete title to semantics, and do not clip or displace favourite or lifecycle actions

#### Scenario: Detail lifecycle actions remain available
- **WHEN** the user opens `Key('document_detail_menu')`
- **THEN** Rename, Move to folder, Duplicate, Archive/Restore, and Move to Trash remain reachable through their existing stable keys and semantics

#### Scenario: Detail presentation variants
- **WHEN** Detail is displayed offline in light or dark mode on a phone or tablet
- **THEN** metadata and actions remain readable, unclipped, accessible, and require no network request for locally available content

#### Scenario: End-to-end Details coverage
- **WHEN** the `organise` end-to-end flow opens `Key('viewer_document_details_button')`
- **THEN** it reaches `document_detail_screen`, observes metadata without a page strip, completes the requested lifecycle action, and returns deterministically

### Requirement: Cloud-backed library entries
On iOS with iCloud selected, the library SHALL distinguish remote-only, downloading, locally available, and failed cloud content without treating an undownloaded payload as a missing document.

#### Scenario: Remote-only entry remains actionable
- **WHEN** a reconciled PDF is remote-only
- **THEN** its document row remains navigable and exposes `document_cloud_status_<document-id>` with the current availability

#### Scenario: Byte-reading operation waits for download
- **WHEN** a thumbnail, viewer, editor, share, or print operation needs a remote-only PDF
- **THEN** the operation invokes the injected download use case, reports bounded progress, and reads bytes only after the platform confirms availability

#### Scenario: Password-protected PDF on a new device
- **WHEN** a protected PDF is discovered but its password is absent from that device's secure storage
- **THEN** the PDF remains visible and prompts for its password when opened rather than synchronizing or fabricating a credential

#### Scenario: Device-local metadata limitation
- **WHEN** a PDF is first discovered on another device
- **THEN** DocScanly reconstructs metadata available from the folder and PDF but does not claim that unsynchronized favourites, archive state, or custom ordering transferred

### Requirement: Library remains usable during cloud conditions
The library SHALL preserve local-first operations for downloaded content and SHALL clearly constrain operations that require unavailable remote bytes.

#### Scenario: Downloaded document while offline
- **WHEN** the device is offline and a cloud-backed document is downloaded
- **THEN** supported browse, view, edit, folder, Trash, restore, and purge operations continue locally and pending cloud synchronization is indicated

#### Scenario: Remote-only document while offline
- **WHEN** the device is offline and a cloud-backed document is remote-only
- **THEN** its row remains visible and the requested byte-reading action shows a retryable download-required state

#### Scenario: Android behavior remains local
- **WHEN** the library runs on Android
- **THEN** all library and folder operations continue against MediaStore-backed `Documents/DocScanly` with no iCloud controls or network request

#### Scenario: Cloud item presentation variants
- **WHEN** document rows and dashboard tiles preview remote, downloading, available, and failed states in light or dark mode on phone or tablet
- **THEN** status is accessible, bounded, and does not cause clipping, overflow, or eager payload loading

### Requirement: Files-inspired adaptive library grid and search
Dashboard and open-folder browsing SHALL present folders and documents in a clean, lazy, stable-geometry grid with a rounded platform-adaptive search control. A persistent Large/Small control SHALL let the user preserve the current two-column compact layout or choose a denser three-column compact layout; wider iPad and tablet widths SHALL add columns according to the selected density, available width, and documented minimum readable tile extents. The presentation SHALL use DocScanly theme tokens and original assets while following a restrained native information hierarchy.

#### Scenario: Two-column phone grid
- **WHEN** Dashboard or an open folder is displayed at a normal compact phone width and supported standard text scale
- **THEN** `Key('dashboard_content_grid')` presents exactly two columns with consistent margins, gaps, and tile geometry

#### Scenario: Choose Small display density
- **WHEN** the user chooses Small from `Key('dashboard_display_size_menu')`
- **THEN** `Key('dashboard_content_grid')` presents three stable columns at compact phone width and proportionally more columns at wider widths, with thumbnails approximately 40–50% of Large area

#### Scenario: Choose Large display density
- **WHEN** the user chooses Large from `Key('dashboard_display_size_menu')`
- **THEN** the existing two-column compact layout is restored without changing document order, selection, or search state

#### Scenario: Display density persists
- **WHEN** the user leaves and later reopens Dashboard after choosing Small or Large
- **THEN** the chosen density is restored and both modes retain two-line names, accessible semantics, and minimum touch targets

#### Scenario: Adaptive iPad and tablet grid
- **WHEN** the same content is displayed at a wider iPad or Android tablet width, including split-view widths
- **THEN** the grid derives three or more columns when the minimum readable tile extent is satisfied and recalculates without clipping after a width change

#### Scenario: Accessibility width fallback
- **WHEN** supported large text and the available compact width cannot preserve two readable columns with minimum touch targets
- **THEN** the grid uses the documented one-column accessibility fallback, exposes complete metadata to semantics, and does not horizontally scroll or clip content

#### Scenario: Document tile hierarchy
- **WHEN** a document tile with `Key('dashboard_document_<document-id>')` is visible
- **THEN** it presents a prominent bounded portrait preview with `Key('document_thumbnail_<document-id>')`, the document name on at most two lines, modified time, then formatted file size
- **AND** its button semantics announce the complete name, page count, modified time, file size, and selection state without relying on truncated visual text

#### Scenario: Folder tile hierarchy
- **WHEN** a folder tile with `Key('dashboard_folder_<path-token>')` is visible
- **THEN** it presents a restrained folder preview or platform-appropriate folder glyph, the folder name on at most two lines, modified time, then recursive document count rather than a misleading byte size
- **AND** its button semantics announce the complete folder name, modified time, and document count

#### Scenario: Long names preserve grid rhythm
- **WHEN** folder or document names exceed two visual lines
- **THEN** visual text is ellipsized after the second line, the full name remains available to semantics, and neighboring tiles retain aligned metadata and stable height

#### Scenario: Rounded search control
- **WHEN** Dashboard or an open folder is displayed
- **THEN** `Key('dashboard_search_field')` is a rounded platform-adaptive search control with semantics label “Search documents and folders”, a search keyboard action, and native-feeling focus treatment

#### Scenario: Clear and dismiss search
- **WHEN** the search query is non-empty
- **THEN** `Key('dashboard_search_clear')` with semantics label “Clear search” is reachable and clears the query without leaving stale results
- **AND** any platform-appropriate cancel or dismiss action closes the keyboard without discarding library content

#### Scenario: Search results use the same grid
- **WHEN** a query returns matching folders or documents
- **THEN** results appear in `Key('dashboard_content_grid')` with the same tile hierarchy, adaptive columns, lazy previews, navigation, and selection behavior

#### Scenario: Search has no matches
- **WHEN** a non-empty query returns no results
- **THEN** `Key('document_list_empty_state')` identifies the query in accessible text and the clear-search action remains available

#### Scenario: Selection does not reflow tiles
- **WHEN** document selection mode begins or a tile's selected state changes
- **THEN** the grid column count, tile size, title position, and metadata position remain unchanged while an accessible selected indicator and subtle theme-colour treatment appear

#### Scenario: Lazy thumbnail grid performance
- **WHEN** a folder contains thousands of documents and the user scrolls quickly
- **THEN** the lazy grid builds visible and near-visible tiles only, requests bounded thumbnails for those tiles, cancels or ignores obsolete work, uses stable lightweight placeholders, and does not retain full-resolution page images

#### Scenario: Grid presentation variants
- **WHEN** Dashboard and folder grids are used offline in light or dark mode on iPhone, iPad, Android phone, or Android tablet with long names and supported text scales
- **THEN** search, previews, titles, metadata, selection, empty/loading/error states, and touch targets remain readable, accessible, unclipped, and require no network request

#### Scenario: End-to-end grid and search coverage
- **WHEN** the `browse_and_view` and `organise` end-to-end flows browse seeded folders and documents on compact and wide fixtures
- **THEN** they observe the specified column behavior, search by `dashboard_search_field`, open a matching tile, and select multiple documents without tile reflow exclusively through keys and semantics

### Requirement: Bulk document selection and lifecycle actions
Dashboard and open-folder document lists SHALL allow document-only multi-selection through long press or an explicit Select control, and SHALL provide Select all, Archive, and confirmed Move to Trash actions with deterministic per-document outcomes.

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

#### Scenario: Bulk archive
- **WHEN** the user activates `Key('dashboard_bulk_archive')` with semantics label “Archive selected documents”
- **THEN** the action submits once, shows bounded progress, archives each selected document in deterministic list order, and removes successful documents from the active list

#### Scenario: Bulk trash confirmation
- **WHEN** the user activates `Key('dashboard_bulk_trash')` with semantics label “Move selected documents to Trash”
- **THEN** `Key('dashboard_bulk_trash_confirm')` names the selected count and recovery consequence before any document is moved

#### Scenario: Partial bulk failure
- **WHEN** a bulk action succeeds for some selected documents and fails for others
- **THEN** successful documents reflect the new lifecycle state, failed documents remain selected, and a visible summary reports succeeded and failed counts with a retry action

#### Scenario: Repeated bulk submission is prevented
- **WHEN** a bulk archive or Trash action is running
- **THEN** all bulk submit controls are disabled and repeated taps do not start another mutation

#### Scenario: Exit selection
- **WHEN** the user activates `Key('dashboard_selection_cancel')` with semantics label “Cancel selection”
- **THEN** selection mode ends, the selection is cleared, and no lifecycle action occurs

#### Scenario: Bulk selection presentation variants
- **WHEN** selection is used offline in light or dark mode on a phone or tablet at a supported large text scale
- **THEN** selected state, counts, actions, progress, and failures remain readable, reachable, unclipped, and require no network request

#### Scenario: End-to-end bulk coverage
- **WHEN** the `organise` end-to-end flow selects multiple documents in Dashboard and an open folder
- **THEN** it archives them and confirms moving them to Trash exclusively through the specified keys and visible outcomes

### Requirement: Reviewed move and duplicate workflows
Document Detail SHALL load real folder destinations and SHALL review move and duplicate inputs before mutating storage. Loading, genuine emptiness, failure, cancellation, progress, and success SHALL be distinguishable.

#### Scenario: Move picker loads current folder hierarchy
- **WHEN** the user activates `Key('document_move_button')`
- **THEN** `Key('document_move_picker')` loads Root and eligible active folders from the library, including folders created before Detail opened, and does not report “no folders” while loading

#### Scenario: Choose a move destination
- **WHEN** the user selects `Key('document_move_folder_<folder-id>')` with semantics label “Move to <folder path>” and activates `Key('document_move_confirm')`
- **THEN** the document moves once, Detail refreshes its displayed path, and the source and destination folder counts update

#### Scenario: Current destination is excluded
- **WHEN** the move picker lists destinations
- **THEN** the document's current folder is not offered as a changed destination and confirmation remains disabled until an eligible destination is selected

#### Scenario: Folder loading failure
- **WHEN** folder options cannot be loaded
- **THEN** the picker displays a labelled error and retry control instead of an empty-folder message, and no move occurs

#### Scenario: Genuine empty folder hierarchy
- **WHEN** the library contains no eligible destination other than the current location
- **THEN** the picker explains that there is no other folder and provides access to Root when Root is eligible

#### Scenario: Duplicate opens a review
- **WHEN** the user activates the Duplicate action
- **THEN** `Key('document_duplicate_dialog')` shows the source document, a collision-safe proposed copy name in `Key('document_duplicate_name')`, and the destination in `Key('document_duplicate_folder')`

#### Scenario: Confirm reviewed duplicate
- **WHEN** the user supplies a valid distinct name and eligible destination and activates `Key('document_duplicate_confirm')`
- **THEN** exactly one independent copy is created, “Created <name>” is announced, and typed navigation opens the new document with its name and destination visible

#### Scenario: Duplicate cancellation
- **WHEN** the user cancels the duplicate review
- **THEN** no file or document record is created and the original Detail screen remains unchanged

#### Scenario: Repeated duplicate confirmation is prevented
- **WHEN** duplication is submitting
- **THEN** confirmation is disabled and repeated taps cannot create additional copies or navigate more than once

#### Scenario: Reviewed workflow presentation variants
- **WHEN** move and duplicate workflows are displayed offline in light or dark mode on a phone or tablet with long names and supported large text
- **THEN** all names, destinations, validation, and actions remain readable, scrollable, accessible, and require no network request

#### Scenario: End-to-end move and duplicate coverage
- **WHEN** the `organise` end-to-end flow creates a folder, opens Detail, moves a document, and duplicates it with a changed name and destination
- **THEN** the flow observes the created folder in the move picker and exactly one clearly named duplicate at the selected destination
