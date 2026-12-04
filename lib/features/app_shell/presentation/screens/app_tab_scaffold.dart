/// The application's three destinations.
library;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/features/app_shell/presentation/shell_keys.dart';
import 'package:material_ui/material_ui.dart';

/// Which destination the tab bar is showing.
enum AppTab {
  /// The library: folders, documents, search.
  dashboard,

  /// Settings.
  settings,
}

/// The persistent tab bar and whichever destination is selected.
///
/// Three controls, but only two of them are places. Create PDF is an *action*:
/// it starts a session and pushes the page table above the shell, leaving the
/// previously selected destination selected underneath. A Create tab that
/// stayed selected after the user backed out would leave the bar highlighting
/// a screen that is not there (`design.md` D10).
///
/// Visually, Create is the one accent pill in the whole bar (the design's
/// single bold move); the selected destination sits on the accent-container
/// indicator and unselected destinations recede in slate.
class AppTabScaffold extends StatelessWidget {
  /// Creates the scaffold.
  const AppTabScaffold({
    required this.tab,
    required this.child,
    required this.onTabSelected,
    required this.onCreate,
    super.key,
  });

  /// The destination currently selected.
  final AppTab tab;

  /// The destination's own content.
  final Widget child;

  /// Called when the user picks a destination.
  final ValueChanged<AppTab> onTabSelected;

  /// Called when the user starts a new document.
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final usesCupertinoBar = Theme.of(context).platform == TargetPlatform.iOS;

    return Scaffold(
      key: ShellKeys.tabScaffold,
      body: child,
      bottomNavigationBar: usesCupertinoBar
          ? _CupertinoAppTabBar(
              tab: tab,
              onTabSelected: onTabSelected,
              onCreate: onCreate,
            )
          : _MaterialAppTabBar(
              tab: tab,
              onTabSelected: onTabSelected,
              onCreate: onCreate,
            ),
    );
  }
}

/// Renders the native iOS tab-bar treatment.
class _CupertinoAppTabBar extends StatelessWidget {
  const _CupertinoAppTabBar({
    required this.tab,
    required this.onTabSelected,
    required this.onCreate,
  });

  final AppTab tab;
  final ValueChanged<AppTab> onTabSelected;
  final VoidCallback onCreate;

  /// The largest text scale the bar's labels follow.
  static const _maxLabelScale = 1.5;

  /// The native bar's content height at the default text size.
  static const _baseHeight = 50.0;

  /// How much taller a real label line is than its font size.
  ///
  /// SF Pro's line is about 1.19 times its size; a little headroom above that
  /// keeps the icon, pill and label inside the item on any device.
  static const _lineHeightFactor = 1.25;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final mediaQuery = MediaQuery.of(context);
    final bottomInset = mediaQuery.viewPadding.bottom;
    // A scaled label line is taller than the 50pt row was laid out for; on a
    // device with no bottom inset there is no spare room below to absorb it,
    // so the bar grows by the label's extra line height (up to the clamp).
    final labelSize =
        CupertinoTheme.of(context).textTheme.tabLabelTextStyle.fontSize ??
        tokens.spacing.m;
    final labelGrowth =
        mediaQuery.textScaler
            .clamp(maxScaleFactor: _maxLabelScale)
            .scale(labelSize) -
        labelSize;
    final barHeight =
        _baseHeight +
        bottomInset +
        (labelGrowth * _lineHeightFactor).clamp(0, double.infinity).ceil();

    // CupertinoTabBar normally reserves the home-indicator inset below its
    // 50pt content row. On taller iPhone insets that makes the controls appear
    // pinned to the top of the complete visible bar. Give the bar the same
    // total height but let its full-width tap regions and visual groups use
    // that height, keeping them optically centred with clearance below.
    // Like the native UITabBar, the labels grow only a little with the text
    // scale; the full-size name is still announced by each item's semantics.
    // The inset override is the outer widget: `copyWith` keeps the scaler it
    // was given, so placed inside the clamp it would restore the unclamped
    // text scale and the labels would no longer stop at the maximum.
    return MediaQuery(
      data: mediaQuery.copyWith(
        viewPadding: EdgeInsets.fromLTRB(
          mediaQuery.viewPadding.left,
          mediaQuery.viewPadding.top,
          mediaQuery.viewPadding.right,
          0,
        ),
      ),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: _maxLabelScale,
        child: CupertinoTabBar(
          height: barHeight,
          // Create is an action, not navigation state. Keeping the selected index
          // on 0 or 2 prevents it from looking selected after a cancelled scan.
          currentIndex: tab == AppTab.dashboard ? 0 : 2,
          backgroundColor: tokens.paper,
          activeColor: tokens.ink,
          inactiveColor: tokens.slate,
          border: Border(top: BorderSide(color: tokens.hairline)),
          iconSize: 25,
          onTap: (index) {
            switch (index) {
              case 0:
                onTabSelected(AppTab.dashboard);
              case 1:
                onCreate();
              case 2:
                onTabSelected(AppTab.settings);
            }
          },
          items: const [
            BottomNavigationBarItem(
              icon: _CupertinoTabItem(
                icon: CupertinoIcons.folder,
                label: 'Dashboard',
                key: ShellKeys.dashboardTab,
                semanticsLabel: ShellSemantics.dashboardTab,
              ),
              activeIcon: _CupertinoTabItem(
                icon: CupertinoIcons.folder_fill,
                label: 'Dashboard',
                key: ShellKeys.dashboardTab,
                semanticsLabel: ShellSemantics.dashboardTab,
                selected: true,
              ),
            ),
            BottomNavigationBarItem(
              icon: _CupertinoTabItem(
                icon: CupertinoIcons.add,
                label: 'Create',
                key: ShellKeys.createTab,
                semanticsLabel: ShellSemantics.createButton,
                accent: true,
              ),
            ),
            BottomNavigationBarItem(
              icon: _CupertinoTabItem(
                icon: CupertinoIcons.gear,
                label: 'Settings',
                key: ShellKeys.settingsTab,
                semanticsLabel: ShellSemantics.settingsTab,
              ),
              activeIcon: _CupertinoTabItem(
                icon: CupertinoIcons.gear_solid,
                label: 'Settings',
                key: ShellKeys.settingsTab,
                semanticsLabel: ShellSemantics.settingsTab,
                selected: true,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Centers an iOS tab icon and label as one visual unit.
///
/// `CupertinoTabBar` normally lays out its icon in an expanding region above
/// a separately bottom-aligned label. Keeping the pair in one compact column
/// gives all three items the same optical vertical centre while the tab bar
/// continues to own its native safe-area inset and separator.
class _CupertinoTabItem extends StatelessWidget {
  const _CupertinoTabItem({
    required this.icon,
    required this.label,
    required this.semanticsLabel,
    super.key,
    this.selected = false,
    this.accent = false,
  });

  final IconData icon;
  final String label;
  final String semanticsLabel;
  final bool selected;

  /// Whether this item is the Create action, drawn as the accent pill.
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final scheme = Theme.of(context).colorScheme;
    // Every item gets the same pill-shaped box so icons and labels line up
    // across the bar; only its fill differs.
    final Color fill;
    final Color? iconColour;
    if (accent) {
      fill = tokens.accent;
      iconColour = tokens.onAccent;
    } else if (selected) {
      fill = scheme.secondaryContainer;
      iconColour = scheme.onSecondaryContainer;
    } else {
      fill = Colors.transparent;
      iconColour = null;
    }
    return Semantics(
      label: semanticsLabel,
      selected: selected,
      button: true,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _Pill(
            colour: fill,
            padding: EdgeInsets.symmetric(
              horizontal: tokens.spacing.m,
              vertical: tokens.spacing.xs / 2,
            ),
            child: Icon(icon, color: iconColour),
          ),
          SizedBox(height: tokens.spacing.xs / 2),
          // One line, always: a wrapped label would lift its icon above its
          // neighbours' and break the bar's single baseline.
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// A pill-shaped fill behind a tab icon.
class _Pill extends StatelessWidget {
  const _Pill({
    required this.colour,
    required this.padding,
    required this.child,
  });

  final Color colour;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: colour,
      borderRadius: context.tokens.radii.pillRadius,
    ),
    child: Padding(padding: padding, child: child),
  );
}

/// The Create action on the Material bar: the bar's single accent pill.
///
/// It occupies the same footprint as the selection indicator, so the three
/// destinations stay evenly weighted while Create alone carries the accent.
class _CreatePill extends StatelessWidget {
  const _CreatePill({required this.semanticsLabel, super.key});

  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Semantics(
      label: semanticsLabel,
      button: true,
      excludeSemantics: true,
      child: _Pill(
        colour: tokens.accent,
        padding: EdgeInsets.symmetric(
          horizontal: tokens.spacing.l,
          vertical: tokens.spacing.xs,
        ),
        child: Icon(Icons.add, color: tokens.onAccent),
      ),
    );
  }
}

/// Renders the native Material 3 Android navigation treatment.
class _MaterialAppTabBar extends StatelessWidget {
  const _MaterialAppTabBar({
    required this.tab,
    required this.onTabSelected,
    required this.onCreate,
  });

  final AppTab tab;
  final ValueChanged<AppTab> onTabSelected;
  final VoidCallback onCreate;

  /// Material 3's own navigation-bar height, used when the theme sets none.
  static const _defaultBarHeight = 80.0;

  /// The text scale `NavigationBar` caps its destination labels at.
  ///
  /// Matches `material_ui`'s own limit, so the bar grows only as far as its
  /// labels actually do.
  static const _maxLabelScale = 1.3;

  @override
  Widget build(BuildContext context) {
    // The bar's height is fixed by default, so a label that wraps at a large
    // text scale would spill past its bottom edge. Grow the bar by the extra
    // height two scaled label lines need instead of clipping them.
    final labelSize =
        Theme.of(context).textTheme.labelMedium?.fontSize ??
        context.tokens.spacing.m;
    final growth =
        MediaQuery.textScalerOf(
          context,
        ).clamp(maxScaleFactor: _maxLabelScale).scale(labelSize) -
        labelSize;
    final baseHeight =
        NavigationBarTheme.of(context).height ?? _defaultBarHeight;

    return NavigationBar(
      height: baseHeight + 2 * growth.clamp(0, double.infinity),
      selectedIndex: tab == AppTab.dashboard ? 0 : 2,
      onDestinationSelected: (index) {
        switch (index) {
          case 0:
            onTabSelected(AppTab.dashboard);
          case 1:
            onCreate();
          case 2:
            onTabSelected(AppTab.settings);
        }
      },
      destinations: const [
        NavigationDestination(
          icon: _TabIcon(
            icon: Icons.folder_outlined,
            key: ShellKeys.dashboardTab,
            semanticsLabel: ShellSemantics.dashboardTab,
          ),
          selectedIcon: _TabIcon(
            icon: Icons.folder,
            key: ShellKeys.dashboardTab,
            semanticsLabel: ShellSemantics.dashboardTab,
            selected: true,
          ),
          label: 'Dashboard',
        ),
        NavigationDestination(
          icon: _CreatePill(
            key: ShellKeys.createTab,
            semanticsLabel: ShellSemantics.createButton,
          ),
          label: 'Create',
          tooltip: ShellSemantics.createButton,
        ),
        NavigationDestination(
          icon: _TabIcon(
            icon: Icons.settings_outlined,
            key: ShellKeys.settingsTab,
            semanticsLabel: ShellSemantics.settingsTab,
          ),
          selectedIcon: _TabIcon(
            icon: Icons.settings,
            key: ShellKeys.settingsTab,
            semanticsLabel: ShellSemantics.settingsTab,
            selected: true,
          ),
          label: 'Settings',
        ),
      ],
    );
  }
}

class _TabIcon extends StatelessWidget {
  const _TabIcon({
    required this.icon,
    required this.semanticsLabel,
    super.key,
    this.selected = false,
  });

  final IconData icon;
  final String semanticsLabel;
  final bool selected;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticsLabel,
    selected: selected,
    button: true,
    excludeSemantics: true,
    child: Icon(icon),
  );
}
