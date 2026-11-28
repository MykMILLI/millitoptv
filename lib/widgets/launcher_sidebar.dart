import 'package:flutter/material.dart';

import '../theme/millitop_visual_theme.dart';
import 'millitop_focusable.dart';

/// One item in the left sidebar.
class SidebarEntry {
  const SidebarEntry({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.selected = false,
    this.badge = 0,
    this.key,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool selected;
  final int badge;
  final Key? key;
}

/// The TV/desktop left sidebar: logo, who is watching, a short main menu,
/// a smaller "More" group, and Settings at the bottom. Every item is one big
/// remote target; up/down moves through it, right moves into the page.
class LauncherSidebar extends StatelessWidget {
  const LauncherSidebar({
    super.key,
    required this.profileName,
    required this.primary,
    required this.more,
    required this.bottom,
    this.width = 264,
  });

  static const logoAsset = 'assets/native/millitop_logo.png';

  final String profileName;
  final List<SidebarEntry> primary;
  final List<SidebarEntry> more;
  final List<SidebarEntry> bottom;
  final double width;

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final initial = profileName.trim().isEmpty
        ? '?'
        : profileName.trim().characters.first.toUpperCase();
    return Container(
      width: width,
      decoration: BoxDecoration(
        color: Colors.black.withAlpha(70),
        border: Border(right: BorderSide(color: Colors.white.withAlpha(18))),
      ),
      child: FocusTraversalGroup(
        policy: ReadingOrderTraversalPolicy(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 20),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 20),
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      // Light tile keeps the logo's dark rings readable.
                      gradient: const LinearGradient(
                        colors: [Colors.white, Color(0xFFE9E4FF)],
                      ),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Image.asset(
                      logoAsset,
                      errorBuilder: (_, _, _) => Icon(
                        Icons.hub_rounded,
                        color: tokens.accentColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'MILLITOP TV',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            if (profileName.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 18),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: tokens.accentColor,
                      child: Text(
                        initial,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        profileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ],
                ),
              ),
            for (final entry in primary) _SidebarItem(entry: entry, large: true),
            if (more.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
                child: Text(
                  'MORE',
                  style: TextStyle(
                    fontSize: 13,
                    letterSpacing: 1.4,
                    fontWeight: FontWeight.w700,
                    color: tokens.mutedColor,
                  ),
                ),
              ),
              for (final entry in more) _SidebarItem(entry: entry, large: false),
            ],
            if (bottom.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Divider(color: Colors.white.withAlpha(20), height: 1),
              ),
              for (final entry in bottom) _SidebarItem(entry: entry, large: false),
            ],
          ],
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({required this.entry, required this.large});

  final SidebarEntry entry;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final selected = entry.selected;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: MillitopFocusable(
        key: entry.key,
        borderRadius: 16,
        focusScale: 1.02,
        semanticLabel: entry.badge > 0
            ? '${entry.label}, ${entry.badge} new'
            : entry.label,
        onPressed: entry.onPressed,
        child: Container(
          height: large ? 58 : 48,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            gradient: selected
                ? LinearGradient(
                    colors: [
                      tokens.accentColor.withAlpha(160),
                      tokens.accentColor.withAlpha(70),
                    ],
                  )
                : null,
          ),
          child: Row(
            children: [
              Icon(
                entry.icon,
                size: large ? 26 : 22,
                color: selected ? Colors.white : tokens.mutedColor,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  entry.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: large ? 19 : 16,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? Colors.white : Colors.white.withAlpha(215),
                  ),
                ),
              ),
              if (entry.badge > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: tokens.accentColor,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    entry.badge > 99 ? '99+' : '${entry.badge}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
