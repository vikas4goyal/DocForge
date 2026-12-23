/// State for the page table screen.
library;

import 'package:doc_scanly/core/contracts/models/page_draft.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/failure_messages.dart';
import 'package:doc_scanly/features/document_creation/domain/creation_session.dart';
import 'package:equatable/equatable.dart';

/// A page removed from the table, retained so the removal can be undone.
class DeletedDraft extends Equatable {
  /// Creates a record of a deletion.
  const DeletedDraft(this.page, this.index);

  /// The page that was removed.
  final PageDraft page;

  /// Where it was, so undo puts it back rather than appending it.
  final int index;

  @override
  List<Object?> get props => [page, index];
}

/// Where the page table is in its lifecycle.
enum PageTableStatus {
  /// The table is showing its rows and the controls are live.
  ready,

  /// A page is being added — captured, picked, cropped or enhanced.
  addingPage,

  /// Something went wrong.
  failure,
}

/// Immutable state of the page table screen.
///
/// Row 1 is page 1, row 2 is page 2, and so on through row n: the list order
/// *is* the document order, which is why reordering needs no separate model.
class PageTableState extends Equatable {
  const PageTableState._({
    required this.status,
    required this.pages,
    this.lastDeleted,
    this.failure,
  });

  /// An empty session, before any page has been added.
  const PageTableState.initial()
    : this._(status: PageTableStatus.ready, pages: const []);

  /// Where the screen is in its lifecycle.
  final PageTableStatus status;

  /// The pages, in the order they will appear in the PDF.
  final List<PageDraft> pages;

  /// The most recent deletion, while it can still be undone.
  ///
  /// Kept through whatever else happens to the table, and dropped only when
  /// it is undone, replaced by a newer deletion, or the table is cleared. The
  /// Undo control stays on screen for several seconds, and the user is free to
  /// reorder or edit another page in that time; an Undo that had silently
  /// stopped working by the time they pressed it would be worse than none.
  final DeletedDraft? lastDeleted;

  /// What went wrong, when something did.
  final Failure? failure;

  /// The user-facing message for [failure].
  String? get message => failure?.presentation.message;

  /// Whether the table has no pages.
  bool get isEmpty => pages.isEmpty;

  /// Whether the session can be saved.
  bool get canSave => CreationSession.canSave(pages);

  /// Whether an undo is currently on offer.
  bool get canUndo => lastDeleted != null;

  /// Whether a page is being added.
  bool get isAddingPage => status == PageTableStatus.addingPage;

  /// Whether leaving should ask for confirmation first.
  bool get needsDiscardConfirmation =>
      CreationSession.needsDiscardConfirmation(pages);

  /// How many pages the document will have.
  int get pageCount => pages.length;

  /// Returns a copy with the given fields replaced.
  ///
  /// [failure] is cleared unless supplied, so a resolved error cannot outlive
  /// the condition that produced it.
  ///
  /// [lastDeleted] is the opposite: it is kept unless [clearLastDeleted] says
  /// otherwise. Every change to the table goes through here, and clearing it
  /// by default is what used to make Undo do nothing after any other edit.
  PageTableState copyWith({
    PageTableStatus? status,
    List<PageDraft>? pages,
    DeletedDraft? lastDeleted,
    bool clearLastDeleted = false,
    Failure? failure,
  }) => PageTableState._(
    status: status ?? this.status,
    pages: pages ?? this.pages,
    lastDeleted: clearLastDeleted ? null : lastDeleted ?? this.lastDeleted,
    failure: failure,
  );

  @override
  List<Object?> get props => [status, pages, lastDeleted, failure];
}
