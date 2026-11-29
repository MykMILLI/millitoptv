import 'package:flutter/material.dart';

import '../theme/millitop_visual_theme.dart';
import 'launcher_sidebar.dart';

/// Screen shapes the launcher lays out for (touch devices; TV and desktop
/// keep their own layouts).
///
/// Reference devices (logical pixels):
/// * phone: Galaxy S25 Ultra portrait (~412×915), Galaxy Z Fold 7 closed
///   (~393×900);
/// * phoneLandscape: the same phones turned sideways (height under 500);
/// * tablet: Galaxy Tab S9+ portrait (~800×1280), Fold 7 open (~880×790);
/// * wide: Tab S9+ landscape (~1280×800) and desktops use the sidebar.
enum LauncherLayout { phone, phoneLandscape, tablet, wide }

LauncherLayout launcherLayoutFor(Size size) {
  if (size.width >= 1000) return LauncherLayout.wide;
  if (size.height < 500) return LauncherLayout.phoneLandscape;
  if (size.width >= 600) return LauncherLayout.tablet;
  return LauncherLayout.phone;
}

/// A section of the More sheet.
class MobileMenuSection {
  const MobileMenuSection(this.title, this.items);
  final String title;
  final List<SidebarEntry> items;
}

/// Phone/tablet frame: slim top bar, the page, and either a bottom tab bar
/// (phones) or a navigation rail (tablets, unfolded foldables and phones
/// held sideways). Everything else lives in the More sheet.
class MobileShell extends StatelessWidget {
  const MobileShell({
    super.key,
    required this.layout,
    required this.destinations,
    required this.menu,
    required this.profileName,
    required this.body,
    this.connected = true,
    this.onAskMavae,
    this.moreBadge = 0,
    this.onMessages,
    this.unreadMessages = 0,
  });

  final LauncherLayout layout;

  /// Up to four main destinations; More is added automatically.
  final List<SidebarEntry> destinations;
  final List<MobileMenuSection> menu;
  final String profileName;
  final Widget body;
  final bool connected;
  final VoidCallback? onAskMavae;
  final int moreBadge;

  /// Top-bar bell: admin messages (they also pop up when they arrive).
  final VoidCallback? onMessages;
  final int unreadMessages;

  bool get _moreSelected =>
      !destinations.any((d) => d.selected) &&
      menu.any((s) => s.items.any((i) => i.selected));

  int get _selectedIndex {
    final index = destinations.indexWhere((d) => d.selected);
    if (index >= 0) return index;
    return _moreSelected ? destinations.length : 0;
  }

  void _select(BuildContext context, int index) {
    if (index < destinations.length) {
      destinations[index].onPressed();
    } else {
      showMobileMenu(context);
    }
  }

  void showMobileMenu(BuildContext context) {
    final tokens = context.millitopTheme;
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: tokens.panelColor,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (sheetContext) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (context, controller) => ListView(
          key: const ValueKey('mobile-more-sheet'),
          controller: controller,
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            ListTile(
              leading: _Avatar(name: profileName, radius: 20),
              title: Text(
                profileName.isEmpty ? 'MILLITOP TV' : profileName,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(connected ? 'Connected' : 'Offline'),
            ),
            for (final section in menu)
              if (section.items.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                  child: Text(
                    section.title.toUpperCase(),
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.2,
                      fontWeight: FontWeight.w700,
                      color: tokens.accentColor,
                    ),
                  ),
                ),
                for (final item in section.items)
                  ListTile(
                    key: item.key,
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    selected: item.selected,
                    leading: Icon(item.icon, size: 22),
                    title: Text(item.label, style: const TextStyle(fontSize: 15)),
                    trailing: item.badge > 0
                        ? Badge(label: Text('${item.badge}'))
                        : null,
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      item.onPressed();
                    },
                  ),
              ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final theme = Theme.of(context);
    final moreIcon = Badge(
      isLabelVisible: moreBadge > 0,
      label: Text('$moreBadge'),
      child: const Icon(Icons.menu_rounded),
    );
    final topBar = _TopBar(
      profileName: profileName,
      connected: connected,
      showLogo: layout == LauncherLayout.phone,
      onAskMavae: onAskMavae,
      onMessages: onMessages,
      unreadMessages: unreadMessages,
      onProfile: () => showMobileMenu(context),
    );
    final bodyPadding = EdgeInsets.symmetric(
      horizontal: layout == LauncherLayout.tablet ? 24 : 14,
    );

    if (layout == LauncherLayout.phone) {
      return Column(
        children: [
          topBar,
          Expanded(child: Padding(padding: bodyPadding, child: body)),
          NavigationBarTheme(
            data: NavigationBarThemeData(
              height: 64,
              backgroundColor: tokens.panelColor,
              indicatorColor: tokens.accentColor.withAlpha(70),
              labelTextStyle: WidgetStatePropertyAll(
                theme.textTheme.labelSmall?.copyWith(fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
            ),
            child: NavigationBar(
              key: const ValueKey('mobile-bottom-nav'),
              selectedIndex: _selectedIndex,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              onDestinationSelected: (i) => _select(context, i),
              destinations: [
                for (final d in destinations)
                  NavigationDestination(
                    key: d.key,
                    icon: Badge(
                      isLabelVisible: d.badge > 0,
                      label: Text('${d.badge}'),
                      child: Icon(d.icon),
                    ),
                    label: _shortLabel(d.label),
                    tooltip: d.label,
                  ),
                NavigationDestination(
                  key: const ValueKey('mobile-nav-more'),
                  icon: moreIcon,
                  label: 'More',
                ),
              ],
            ),
          ),
        ],
      );
    }

    final extended = layout == LauncherLayout.tablet;
    return Row(
      children: [
        NavigationRailTheme(
          data: NavigationRailThemeData(
            backgroundColor: tokens.panelColor.withAlpha(235),
            indicatorColor: tokens.accentColor.withAlpha(70),
            labelType: extended ? NavigationRailLabelType.all : NavigationRailLabelType.none,
            minWidth: extended ? 84 : 64,
          ),
          child: NavigationRail(
            key: const ValueKey('mobile-nav-rail'),
            selectedIndex: _selectedIndex,
            onDestinationSelected: (i) => _select(context, i),
            groupAlignment: -0.85,
            leading: Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 8),
              child: Image.asset(
                LauncherSidebar.logoAsset,
                height: extended ? 34 : 28,
                errorBuilder: (_, _, _) => Icon(Icons.tv, color: tokens.accentColor),
              ),
            ),
            destinations: [
              for (final d in destinations)
                NavigationRailDestination(
                  icon: Badge(
                    isLabelVisible: d.badge > 0,
                    label: Text('${d.badge}'),
                    child: Icon(d.icon),
                  ),
                  label: Text(_shortLabel(d.label), style: const TextStyle(fontSize: 12)),
                ),
              NavigationRailDestination(
                icon: moreIcon,
                label: const Text('More', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
        VerticalDivider(width: 1, thickness: 1, color: Colors.white.withAlpha(18)),
        Expanded(
          child: Column(
            children: [
              topBar,
              Expanded(child: Padding(padding: bodyPadding, child: body)),
            ],
          ),
        ),
      ],
    );
  }

  static String _shortLabel(String label) => switch (label) {
    'Movies & Series' => 'Movies',
    _ => label,
  };
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.profileName,
    required this.connected,
    required this.showLogo,
    required this.onProfile,
    this.onAskMavae,
    this.onMessages,
    this.unreadMessages = 0,
  });

  final VoidCallback? onMessages;
  final int unreadMessages;
  final String profileName;
  final bool connected;
  final bool showLogo;
  final VoidCallback onProfile;
  final VoidCallback? onAskMavae;

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    return SizedBox(
      key: const ValueKey('mobile-top-bar'),
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            if (showLogo) ...[
              const SizedBox(width: 6),
              Image.asset(
                LauncherSidebar.logoAsset,
                height: 26,
                errorBuilder: (_, _, _) => Icon(Icons.tv, color: tokens.accentColor),
              ),
              const SizedBox(width: 10),
            ] else
              const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'MILLITOP TV',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 1.4),
              ),
            ),
            if (onAskMavae != null)
              IconButton(
                key: const ValueKey('mobile-ask-mavae'),
                tooltip: 'Ask Mavae',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.auto_awesome_rounded, color: tokens.accentColor),
                onPressed: onAskMavae,
              ),
            if (onMessages != null)
              IconButton(
                key: const ValueKey('mobile-messages'),
                tooltip: unreadMessages > 0
                    ? 'Messages ($unreadMessages new)'
                    : 'Messages',
                visualDensity: VisualDensity.compact,
                onPressed: onMessages,
                icon: Badge(
                  isLabelVisible: unreadMessages > 0,
                  label: Text('$unreadMessages'),
                  child: const Icon(Icons.notifications_none_rounded),
                ),
              ),
            Tooltip(
              message: connected ? 'Connected' : 'Offline',
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Icon(
                  connected ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
                  size: 20,
                  color: connected ? Colors.white70 : Colors.orangeAccent,
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('mobile-profile'),
              tooltip: profileName.isEmpty ? 'Menu' : '$profileName · menu',
              visualDensity: VisualDensity.compact,
              onPressed: onProfile,
              icon: _Avatar(name: profileName, radius: 15),
            ),
          ],
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, required this.radius});
  final String name;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final initial = name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    return CircleAvatar(
      radius: radius,
      backgroundColor: tokens.accentColor,
      child: Text(
        initial,
        style: TextStyle(fontSize: radius * 0.95, fontWeight: FontWeight.w700, color: Colors.white),
      ),
    );
  }
}
