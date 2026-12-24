/// Keeps a page surface on the page the viewer asks for.
library;

import 'package:flutter/widgets.dart';

/// Moves the page surface below it when the viewer asks for another page.
///
/// The page number in the viewer's state changes for two reasons, and only one
/// of them needs anything done. When the user scrolls, the surface is already
/// on the new page and is merely reporting it. When the user types a page
/// number, the surface is still where it was and has to be moved. This widget
/// tells the two apart by asking the surface where it is.
///
/// It exists as a widget of its own, apart from the plugin-backed surface it
/// wraps, so that the decision can be tested without a renderer.
class ViewerPageSync extends StatefulWidget {
  /// Creates the widget around [child].
  const ViewerPageSync({
    required this.page,
    required this.shownPage,
    required this.onJump,
    required this.child,
    super.key,
  });

  /// The page the viewer wants shown, counted from one.
  final int page;

  /// The page the surface is showing now, or null when it is not ready to say.
  final int? Function() shownPage;

  /// Moves the surface to a page.
  ///
  /// Also called when the surface is not ready, because only the surface
  /// knows what to do with a request it cannot honour yet.
  final ValueChanged<int> onJump;

  /// The page surface.
  final Widget child;

  @override
  State<ViewerPageSync> createState() => _ViewerPageSyncState();
}

class _ViewerPageSyncState extends State<ViewerPageSync> {
  @override
  void didUpdateWidget(ViewerPageSync oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.page == oldWidget.page) return;

    final requested = widget.page;
    // The surface got there first, which is what scrolling looks like. Jumping
    // anyway would snap the page to its top under the user's finger.
    //
    // Asked now rather than after the frame: the surface can move on to the
    // next page while this frame is laid out, and a comparison made then
    // would mistake an ordinary scroll for a request to go back.
    if (widget.shownPage() == requested) return;

    // Only the move itself waits for the frame to finish. Moving the surface
    // makes it repaint, and it may not be told to while the tree it lives in
    // is still being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onJump(requested);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
