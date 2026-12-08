import 'package:flutter/material.dart';

class MediaQueueRow {
  const MediaQueueRow({
    required this.id,
    required this.title,
    required this.subtitle,
    this.poster,
    this.nowPlaying = false,
    this.canMoveUp = false,
    this.canMoveDown = false,
    this.canRemove = true,
  });
  final String id, title, subtitle;
  final Widget? poster;
  final bool nowPlaying;
  final bool canMoveUp;
  final bool canMoveDown;
  final bool canRemove;
}

/// Parent supplies stable source-qualified IDs and owns the actual queue.
class MovieQueuePanel extends StatelessWidget {
  const MovieQueuePanel({
    super.key,
    required this.items,
    required this.autoplay,
    required this.onAutoplayChanged,
    required this.onPlay,
    required this.onRemove,
    required this.onReorder,
    required this.onMoveUp,
    required this.onMoveDown,
  });
  final List<MediaQueueRow> items;
  final bool autoplay;
  final ValueChanged<bool> onAutoplayChanged;
  final ValueChanged<String> onPlay, onRemove;
  final ValueChanged<String> onMoveUp, onMoveDown;

  /// Receives normalized indices from [onReorderItem].
  final void Function(int oldIndex, int newIndex) onReorder;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (items.isEmpty)
        const Expanded(
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text('Your queue is empty. Add movies from your library.'),
            ),
          ),
        )
      else
        Expanded(
          child: ReorderableListView.builder(
            buildDefaultDragHandles: false,
            itemCount: items.length,
            onReorderItem: onReorder,
            itemBuilder: (context, index) {
              final item = items[index];
              return ListTile(
                key: ValueKey(item.id),
                selected: item.nowPlaying,
                leading: item.poster == null
                    ? const Icon(Icons.movie_outlined)
                    : SizedBox(width: 36, height: 54, child: item.poster),
                title: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  item.nowPlaying ? 'Now playing' : item.subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => onPlay(item.id),
                trailing: item.nowPlaying
                    ? const Icon(Icons.equalizer)
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Move up',
                            onPressed: item.canMoveUp
                                ? () => onMoveUp(item.id)
                                : null,
                            icon: const Icon(Icons.arrow_upward),
                          ),
                          IconButton(
                            tooltip: 'Move down',
                            onPressed: item.canMoveDown
                                ? () => onMoveDown(item.id)
                                : null,
                            icon: const Icon(Icons.arrow_downward),
                          ),
                          ReorderableDragStartListener(
                            index: index,
                            child: const Tooltip(
                              message: 'Drag to reorder',
                              child: Padding(
                                padding: EdgeInsets.all(8),
                                child: Icon(Icons.drag_handle),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Remove from queue',
                            onPressed: item.canRemove
                                ? () => onRemove(item.id)
                                : null,
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
              );
            },
          ),
        ),
      SwitchListTile(
        title: const Text('Autoplay queue'),
        value: autoplay,
        onChanged: onAutoplayChanged,
      ),
    ],
  );
}

class EpisodeRow {
  const EpisodeRow({
    required this.id,
    required this.season,
    required this.number,
    required this.title,
    required this.subtitle,
    this.thumbnail,
    this.nowPlaying = false,
    this.progress = 0,
  });
  final String id, title, subtitle;
  final int season, number;
  final Widget? thumbnail;
  final bool nowPlaying;

  /// Share of the episode already watched, 0 to 1. Nearly all of it counts
  /// as watched.
  final double progress;

  bool get watched => progress >= 0.9;
  bool get inProgress => progress > 0.02 && !watched;
}

class SeriesEpisodesPanel extends StatelessWidget {
  const SeriesEpisodesPanel({
    super.key,
    required this.seasons,
    required this.selectedSeason,
    required this.onSeasonChanged,
    required this.episodes,
    required this.onPlay,
    required this.autoplay,
    required this.onAutoplayChanged,
    this.loading = false,
    this.error,
    this.onRetry,
  });
  final List<int> seasons;
  final int? selectedSeason;
  final ValueChanged<int> onSeasonChanged;
  final List<EpisodeRow> episodes;
  final ValueChanged<String> onPlay;
  final bool autoplay, loading;
  final ValueChanged<bool> onAutoplayChanged;
  final String? error;
  final VoidCallback? onRetry;

  static const Color _watchedColor = Color(0xFF3DDC84);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final uniqueSeasons = seasons.toSet().toList()..sort();
    final inSeason = [
      for (final e in episodes)
        if (e.season == selectedSeason) e,
    ];
    final watchedCount = inSeason.where((e) => e.watched).length;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                isExpanded: true,
                hint: const Text('Choose season'),
                value: uniqueSeasons.contains(selectedSeason)
                    ? selectedSeason
                    : null,
                items: [
                  for (final season in uniqueSeasons)
                    DropdownMenuItem(
                      value: season,
                      child: Text(season == 0 ? 'Specials' : 'Season $season'),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) onSeasonChanged(v);
                },
              ),
            ),
          ),
        ),
        if (inSeason.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
            child: Row(
              children: [
                Text(
                  '$watchedCount of ${inSeason.length} watched',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: Colors.white70,
                    letterSpacing: 0.3,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: watchedCount / inSeason.length,
                      minHeight: 3,
                      backgroundColor: Colors.white.withValues(alpha: 0.10),
                      valueColor: const AlwaysStoppedAnimation(_watchedColor),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (loading)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else if (error != null)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(error!),
                  if (onRetry != null)
                    TextButton(onPressed: onRetry, child: const Text('Retry')),
                ],
              ),
            ),
          )
        else
          Expanded(
            child: inSeason.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('No episodes in this season.'),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    itemCount: inSeason.length,
                    itemBuilder: (context, index) =>
                        _row(context, inSeason[index], accent),
                  ),
          ),
        const Divider(height: 1),
        SwitchListTile(
          dense: true,
          title: const Text('Autoplay next episode'),
          value: autoplay,
          onChanged: onAutoplayChanged,
        ),
      ],
    );
  }

  Widget _row(BuildContext context, EpisodeRow episode, Color accent) {
    final theme = Theme.of(context);
    final String status;
    final Color statusColor;
    if (episode.nowPlaying) {
      status = 'NOW PLAYING';
      statusColor = accent;
    } else if (episode.watched) {
      status = 'WATCHED';
      statusColor = _watchedColor;
    } else if (episode.inProgress) {
      status = '${(episode.progress * 100).round()}% WATCHED';
      statusColor = Colors.white70;
    } else {
      status = '';
      statusColor = Colors.white54;
    }
    final blurb = episode.subtitle.trim();
    final showBlurb =
        blurb.isNotEmpty && !RegExp(r'^Season \d+$').hasMatch(blurb);
    return Semantics(
      button: true,
      selected: episode.nowPlaying,
      label:
          'Episode ${episode.number}, ${episode.title}'
          '${episode.watched ? ', watched' : ''}'
          '${episode.nowPlaying ? ', now playing' : ''}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Material(
          color: episode.nowPlaying
              ? accent.withValues(alpha: 0.14)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => onPlay(episode.id),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _thumbnail(episode, accent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'EPISODE ${episode.number}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: Colors.white54,
                                letterSpacing: 0.8,
                              ),
                            ),
                            if (status.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Text(
                                status,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: statusColor,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          episode.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: episode.nowPlaying ? accent : null,
                          ),
                        ),
                        if (showBlurb)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              blurb,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: Colors.white60,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    episode.nowPlaying
                        ? Icons.equalizer
                        : (episode.watched
                              ? Icons.check_circle
                              : Icons.play_arrow_rounded),
                    size: 22,
                    color: episode.nowPlaying
                        ? accent
                        : (episode.watched ? _watchedColor : Colors.white60),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _thumbnail(EpisodeRow episode, Color accent) {
    return SizedBox(
      width: 104,
      height: 58,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: Colors.white.withValues(alpha: 0.07),
              child: episode.thumbnail ??
                  Center(
                    child: Text(
                      '${episode.number}',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white38,
                      ),
                    ),
                  ),
            ),
            if (episode.watched && !episode.nowPlaying)
              ColoredBox(color: Colors.black.withValues(alpha: 0.45)),
            if (episode.watched)
              const Positioned(
                right: 4,
                top: 4,
                child: Icon(
                  Icons.check_circle,
                  size: 18,
                  color: _watchedColor,
                ),
              ),
            if (episode.inProgress)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LinearProgressIndicator(
                  value: episode.progress,
                  minHeight: 3,
                  backgroundColor: Colors.black.withValues(alpha: 0.5),
                  valueColor: AlwaysStoppedAnimation(accent),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
