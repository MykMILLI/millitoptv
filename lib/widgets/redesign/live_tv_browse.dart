import 'package:flutter/material.dart';

import '../../theme/millitop_visual_theme.dart';

/// One row in the Live TV search results (a channel or a programme).
class LiveTvSearchHit {
  const LiveTvSearchHit({required this.title, this.detail, this.live = false});

  final String title;
  final String? detail;
  final bool live;
}

/// Search results grouped as Categories, Channels and On now.
/// Presentation-only: the parent filters and acts on taps.
class LiveTvSearchResults extends StatelessWidget {
  const LiveTvSearchResults({
    super.key,
    required this.categories,
    required this.channels,
    required this.onNow,
    required this.onCategory,
    required this.onChannel,
    required this.onProgramme,
    this.channelCount,
  });

  final List<String> categories;
  final List<LiveTvSearchHit> channels;
  final List<LiveTvSearchHit> onNow;
  final ValueChanged<int> onCategory, onChannel, onProgramme;

  /// Total matching channels, when more than [channels] are listed below.
  final int? channelCount;

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    if (categories.isEmpty && channels.isEmpty && onNow.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text(
          'No channels, categories or programmes match.',
          style: TextStyle(color: tokens.mutedColor),
        ),
      );
    }
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          color: tokens.mutedColor,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
        ),
      ),
    );
    Widget hit(
      LiveTvSearchHit item,
      VoidCallback onTap,
      IconData icon,
    ) => ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      leading: Icon(icon, size: 20),
      title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: item.detail == null
          ? null
          : Text(item.detail!, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: item.live
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFFF5A6A),
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Text(
                'LIVE',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                ),
              ),
            )
          : null,
      onTap: onTap,
    );
    return Column(
      key: const ValueKey('live-tv-search-results'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (categories.isNotEmpty) ...[
          heading('Categories'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < categories.length; i++)
                ActionChip(
                  avatar: const Icon(Icons.folder_open_outlined, size: 16),
                  label: Text(categories[i]),
                  onPressed: () => onCategory(i),
                ),
            ],
          ),
        ],
        if (channels.isNotEmpty) ...[
          heading(
            channelCount != null && channelCount! > channels.length
                ? 'Channels · $channelCount'
                : 'Channels',
          ),
          for (var i = 0; i < channels.length; i++)
            hit(channels[i], () => onChannel(i), Icons.live_tv_outlined),
        ],
        if (onNow.isNotEmpty) ...[
          heading('On now'),
          for (var i = 0; i < onNow.length; i++)
            hit(onNow[i], () => onProgramme(i), Icons.schedule),
        ],
      ],
    );
  }
}

/// Quick filters: viewing modes (All, Favourites, ...) then the most used
/// categories, with "All categories" for the rest.
class LiveTvQuickFilters extends StatelessWidget {
  const LiveTvQuickFilters({
    super.key,
    required this.modes,
    required this.selectedMode,
    required this.categories,
    required this.selectedCategory,
    required this.onMode,
    required this.onCategory,
    required this.onAllCategories,
  });

  /// (id, label) pairs.
  final List<(String, String)> modes;
  final String selectedMode;
  final List<String> categories;
  final String selectedCategory;
  final ValueChanged<String> onMode, onCategory;
  final VoidCallback onAllCategories;

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final pinned =
        selectedCategory != 'All' && !categories.contains(selectedCategory);
    return SingleChildScrollView(
      key: const ValueKey('live-tv-quick-filters'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (id, label) in modes)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(label),
                selected: selectedMode == id && selectedCategory == 'All',
                onSelected: (_) => onMode(id),
              ),
            ),
          Container(
            width: 1,
            height: 24,
            margin: const EdgeInsets.only(right: 8),
            color: tokens.softBorder,
          ),
          if (pinned)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(selectedCategory),
                selected: true,
                onSelected: (_) => onCategory('All'),
              ),
            ),
          for (final category in categories)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(category),
                selected: selectedCategory == category,
                onSelected: (_) =>
                    onCategory(selectedCategory == category ? 'All' : category),
              ),
            ),
          ActionChip(
            key: const ValueKey('live-tv-all-categories'),
            avatar: const Icon(Icons.apps, size: 16),
            label: const Text('All categories'),
            onPressed: onAllCategories,
          ),
        ],
      ),
    );
  }
}

/// Searchable list of every category; returns the chosen one ('All' clears).
Future<String?> showLiveTvCategoryPicker(
  BuildContext context, {
  required List<String> categories,
  required String selected,
}) {
  return showDialog<String>(
    context: context,
    builder: (dialogContext) {
      var query = '';
      return StatefulBuilder(
        builder: (context, setDialogState) {
          final matches = categories
              .where((item) => item.toLowerCase().contains(query.toLowerCase()))
              .toList();
          return AlertDialog(
            title: const Text('All categories'),
            content: SizedBox(
              width: 420,
              height: 480,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    decoration: const InputDecoration(
                      hintText: 'Find a category',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (value) => setDialogState(() => query = value),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (_, index) {
                        final item = matches[index];
                        return ListTile(
                          leading: Icon(
                            item == selected
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                          ),
                          title: Text(item),
                          onTap: () => Navigator.of(dialogContext).pop(item),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}
