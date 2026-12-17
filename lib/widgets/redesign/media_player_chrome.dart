import '../../screens/watch_party_panel.dart';
import '../../services/watch_party/watch_party_service.dart';
import 'package:flutter/material.dart';
import '../cast_button.dart';
import '../mavae_mark.dart';

enum PlayerSidePanel { none, queue, episodes }

/// Overlay only. Does not create, open, dispose or replace the native player.
class MediaPlayerChrome extends StatefulWidget {
  const MediaPlayerChrome({
    super.key,
    required this.video,
    required this.title,
    required this.metadata,
    this.description,
    this.poster,
    required this.playing,
    required this.position,
    required this.duration,
    required this.volume,
    required this.muted,
    required this.speed,
    required this.onPlayPause,
    required this.onSeek,
    required this.onSeekBack,
    required this.onSeekForward,
    required this.onToggleMute,
    required this.onVolumeChanged,
    required this.onDescription,
    required this.onSubtitles,
    required this.onSpeed,
    required this.onSettings,
    required this.onFullscreen,
    required this.onBack,
    this.onSleepTimer,
    this.onWatchParty,
    this.onMavae,
    this.sleepTimerActive = false,
    this.sleepTimerRemaining,
    this.nowPlayingLabel,
    this.upNextLabel,
    this.autoplayOn,
    this.onPipHome,
    this.onToggleFavorite,
    this.favoriteActive = false,
    this.onAddToPlaylist,
    this.onPreviousQueueItem,
    this.onNextQueueItem,
    this.queuePositionLabel,
    required this.panel,
    required this.onPanelChanged,
    required this.queuePanel,
    required this.seekIntervalSeconds,
    this.episodesPanel,
    this.onPreviousEpisode,
    this.onNextEpisode,
    this.fullscreen = false,
    this.visible = true,
    this.onReveal,
  });
  final Widget video;
  final String title, metadata;
  final String? description;
  final Widget? poster;
  final bool playing, muted, fullscreen, visible;
  final Duration position, duration;
  final double volume, speed;
  final VoidCallback onPlayPause, onSeekBack, onSeekForward, onToggleMute;
  final VoidCallback onDescription,
      onSubtitles,
      onSpeed,
      onSettings,
      onFullscreen,
      onBack;
  final VoidCallback? onSleepTimer;

  /// Defaults to starting/opening a watch party for whatever is registered
  /// with [WatchPartyService]. Pass a callback to override.
  final VoidCallback? onWatchParty;

  /// Calls on Mavae over the player; hidden when null.
  final VoidCallback? onMavae;
  final bool sleepTimerActive;

  /// Time left on the sleep timer, shown beside its button while it runs.
  final Duration? sleepTimerRemaining;

  /// What is playing and what plays after it, shown whenever the controls
  /// are, whether or not autoplay is on.
  final String? nowPlayingLabel;
  final String? upNextLabel;
  final bool? autoplayOn;
  final VoidCallback? onPipHome;
  final VoidCallback? onToggleFavorite;
  final bool favoriteActive;
  final VoidCallback? onAddToPlaylist;
  final VoidCallback? onPreviousQueueItem;
  final VoidCallback? onNextQueueItem;
  final String? queuePositionLabel;
  final VoidCallback? onPreviousEpisode, onNextEpisode, onReveal;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<double> onVolumeChanged;
  final PlayerSidePanel panel;
  final ValueChanged<PlayerSidePanel> onPanelChanged;
  final Widget queuePanel;
  final Widget? episodesPanel;
  final int seekIntervalSeconds;
  @override
  State<MediaPlayerChrome> createState() => _MediaPlayerChromeState();
}

class _MediaPlayerChromeState extends State<MediaPlayerChrome> {
  double? _scrub;
  String _time(Duration d) {
    final s = d.inSeconds < 0 ? 0 : d.inSeconds;
    final mm = ((s ~/ 60) % 60).toString().padLeft(2, '0');
    final ss = (s % 60).toString().padLeft(2, '0');
    return s >= 3600 ? '${s ~/ 3600}:$mm:$ss' : '${s ~/ 60}:$ss';
  }

  Widget _button(
    String label,
    IconData icon,
    VoidCallback? action, {
    bool selected = false,
  }) => IconButton(
    tooltip: label,
    onPressed: action,
    color: selected ? Theme.of(context).colorScheme.primary : null,
    icon: Icon(icon),
  );
  void _toggle(PlayerSidePanel panel) => widget.onPanelChanged(
    widget.panel == panel ? PlayerSidePanel.none : panel,
  );

  Widget _shade({required bool top, required double height}) => IgnorePointer(
    child: Align(
      alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: top
                ? const [Color(0xBF000000), Color(0x00000000)]
                : const [Color(0x00000000), Color(0xE6000000)],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final compact = box.maxWidth < 600;
      final show = widget.visible || widget.panel != PlayerSidePanel.none;
      final max = widget.duration.inMilliseconds > 0
          ? widget.duration.inMilliseconds.toDouble()
          : 1.0;
      final pos = (_scrub ?? widget.position.inMilliseconds.toDouble())
          .clamp(0.0, max)
          .toDouble();
      final hasEpisodes = widget.episodesPanel != null;

      // Centre cluster: the same position for movies, series and live TV.
      final transport = Row(
        key: const ValueKey('player-transport'),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.onPreviousQueueItem != null)
            _button(
              'Previous queue item',
              Icons.skip_previous,
              widget.onPreviousQueueItem,
            ),
          if (hasEpisodes)
            _button(
              'Previous episode',
              Icons.skip_previous,
              widget.onPreviousEpisode,
            ),
          SizedBox(width: compact ? 4 : 16),
          IconButton(
            tooltip: 'Seek backward ${widget.seekIntervalSeconds}s',
            iconSize: compact ? 32 : 40,
            onPressed: widget.onSeekBack,
            icon: Icon(switch (widget.seekIntervalSeconds) {
              5 => Icons.replay_5,
              10 => Icons.replay_10,
              30 => Icons.replay_30,
              _ => Icons.fast_rewind,
            }),
          ),
          SizedBox(width: compact ? 8 : 24),
          IconButton.filled(
            tooltip: widget.playing ? 'Pause' : 'Play',
            iconSize: compact ? 40 : 52,
            padding: EdgeInsets.all(compact ? 12 : 16),
            onPressed: widget.onPlayPause,
            icon: Icon(widget.playing ? Icons.pause : Icons.play_arrow),
          ),
          SizedBox(width: compact ? 8 : 24),
          IconButton(
            tooltip: 'Seek forward ${widget.seekIntervalSeconds}s',
            iconSize: compact ? 32 : 40,
            onPressed: widget.onSeekForward,
            icon: Icon(switch (widget.seekIntervalSeconds) {
              5 => Icons.forward_5,
              10 => Icons.forward_10,
              30 => Icons.forward_30,
              _ => Icons.fast_forward,
            }),
          ),
          SizedBox(width: compact ? 4 : 16),
          if (hasEpisodes)
            _button('Next episode', Icons.skip_next, widget.onNextEpisode),
          if (widget.onNextQueueItem != null)
            _button('Next queue item', Icons.skip_next, widget.onNextQueueItem),
        ],
      );
      final volume = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _button(
            widget.muted ? 'Unmute' : 'Mute',
            widget.muted || widget.volume == 0
                ? Icons.volume_off
                : Icons.volume_up,
            widget.onToggleMute,
          ),
          SizedBox(
            width: compact ? 76 : 110,
            child: Slider(
              value: widget.volume.clamp(0.0, 100.0).toDouble(),
              min: 0,
              max: 100,
              label: '${widget.volume.round()}%',
              onChanged: widget.onVolumeChanged,
            ),
          ),
          if (widget.queuePositionLabel?.trim().isNotEmpty == true)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(widget.queuePositionLabel!.trim()),
            ),
        ],
      );
      final options = <Widget>[
        if (hasEpisodes)
          TextButton.icon(
            onPressed: () => _toggle(PlayerSidePanel.episodes),
            style: TextButton.styleFrom(
              foregroundColor: widget.panel == PlayerSidePanel.episodes
                  ? Theme.of(context).colorScheme.primary
                  : Colors.white,
            ),
            icon: const Icon(Icons.video_library_outlined),
            label: const Text('Episodes'),
          ),
        TextButton.icon(
          onPressed: () => _toggle(PlayerSidePanel.queue),
          style: TextButton.styleFrom(
            foregroundColor: widget.panel == PlayerSidePanel.queue
                ? Theme.of(context).colorScheme.primary
                : Colors.white,
          ),
          icon: const Icon(Icons.playlist_play),
          label: const Text('Queue'),
        ),
        if (widget.onToggleFavorite != null)
          _button(
            widget.favoriteActive ? 'Remove favorite' : 'Add favorite',
            widget.favoriteActive ? Icons.favorite : Icons.favorite_border,
            widget.onToggleFavorite,
          ),
        if (widget.onAddToPlaylist != null)
          _button(
            'Add to playlist',
            Icons.playlist_add,
            widget.onAddToPlaylist,
          ),
        _button('Subtitles', Icons.closed_caption_outlined, widget.onSubtitles),
        TextButton(
          onPressed: widget.onSpeed,
          style: TextButton.styleFrom(foregroundColor: Colors.white),
          child: Text('${widget.speed.toStringAsFixed(2)}×'),
        ),
        _button(
          'Playback settings',
          Icons.settings_outlined,
          widget.onSettings,
        ),
        if (widget.onPipHome != null)
          _button(
            'PiP and Home',
            Icons.picture_in_picture_alt_outlined,
            widget.onPipHome,
          ),
        _button(
          widget.fullscreen ? 'Exit fullscreen' : 'Fullscreen',
          widget.fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
          widget.onFullscreen,
        ),
      ];
      final scrubber = Row(
        children: [
          Text(_time(Duration(milliseconds: pos.round()))),
          Expanded(
            child: Slider(
              value: pos,
              max: max,
              onChangeStart: widget.duration > Duration.zero
                  ? (v) => setState(() => _scrub = v)
                  : null,
              onChanged: widget.duration > Duration.zero
                  ? (v) => setState(() => _scrub = v)
                  : null,
              onChangeEnd: widget.duration > Duration.zero
                  ? (v) {
                      widget.onSeek(Duration(milliseconds: v.round()));
                      setState(() => _scrub = null);
                    }
                  : null,
            ),
          ),
          Text(_time(widget.duration)),
        ],
      );
      final upNext = widget.upNextLabel?.trim() ?? '';
      final nowPlaying = widget.nowPlayingLabel?.trim() ?? '';
      final bottom = Column(
        key: const ValueKey('player-bottom-bar'),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (upNext.isNotEmpty || nowPlaying.isNotEmpty)
            InkWell(
              key: const ValueKey('player-up-next'),
              borderRadius: BorderRadius.circular(10),
              onTap: () => _toggle(
                hasEpisodes ? PlayerSidePanel.episodes : PlayerSidePanel.queue,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                child: Row(
                  children: [
                    const Icon(Icons.skip_next, size: 18, color: Colors.white),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            if (nowPlaying.isNotEmpty) ...[
                              const TextSpan(
                                text: 'Now: ',
                                style: TextStyle(fontWeight: FontWeight.w800),
                              ),
                              TextSpan(text: nowPlaying),
                            ],
                            if (nowPlaying.isNotEmpty && upNext.isNotEmpty)
                              const TextSpan(text: '    '),
                            if (upNext.isNotEmpty) ...[
                              const TextSpan(
                                text: 'Up next: ',
                                style: TextStyle(fontWeight: FontWeight.w800),
                              ),
                              TextSpan(text: upNext),
                            ],
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    if (widget.autoplayOn != null && upNext.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(
                          widget.autoplayOn!
                              ? 'Autoplay on'
                              : 'Autoplay off',
                          style: TextStyle(
                            color: widget.autoplayOn!
                                ? const Color(0xFF3DDC84)
                                : Colors.white60,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          scrubber,
          if (compact)
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [volume, ...options],
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                volume,
                const SizedBox(width: 12),
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: options,
                  ),
                ),
              ],
            ),
        ],
      );
      final panel = widget.panel == PlayerSidePanel.episodes
          ? widget.episodesPanel
          : widget.queuePanel;
      final top = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _button('Back', Icons.arrow_back, widget.onBack),
          if (widget.poster != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, right: 12),
              child: SizedBox(
                width: compact ? 48 : 64,
                height: compact ? 72 : 96,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: widget.poster!,
                ),
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  widget.metadata,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xD9FFFFFF)),
                ),
              ],
            ),
          ),
          _button(
            'Movie or episode description',
            Icons.info_outline,
            widget.onDescription,
          ),
          // Sends what is playing to a TV or speaker; hidden where Cast
          // isn't available.
          const CastButton(),
          if (widget.onMavae != null)
            IconButton(
              key: const ValueKey('player-ask-mavae'),
              tooltip: 'Ask Mavae',
              onPressed: widget.onMavae,
              icon: const MavaeMark(size: 26),
            ),
          if (widget.onSleepTimer != null)
            _button(
              widget.sleepTimerActive ? 'Sleep timer running' : 'Sleep timer',
              widget.sleepTimerActive
                  ? Icons.timer_outlined
                  : Icons.nightlight_round_outlined,
              widget.onSleepTimer,
              selected: widget.sleepTimerActive,
            ),
          if (widget.onSleepTimer != null &&
              widget.sleepTimerActive &&
              widget.sleepTimerRemaining != null)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(
                _time(widget.sleepTimerRemaining!),
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          if (widget.onWatchParty != null ||
              WatchPartyService.instance.hasLocalPlayback ||
              WatchPartyService.instance.active)
            _button(
              WatchPartyService.instance.active
                  ? 'Watch party'
                  : 'Start a watch party',
              WatchPartyService.instance.active
                  ? Icons.groups
                  : Icons.groups_outlined,
              widget.onWatchParty ?? () => showStartWatchParty(context),
            ),
        ],
      );
      return Stack(
        children: [
          Positioned.fill(child: widget.video),
          if (!show && widget.onReveal != null)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: widget.onReveal,
                child: const SizedBox.expand(),
              ),
            ),
          if (show) ...[
            _shade(top: true, height: box.maxHeight * .3),
            _shade(top: false, height: box.maxHeight * .5),
            Positioned.fill(
              child: IconTheme.merge(
                data: const IconThemeData(color: Colors.white),
                child: DefaultTextStyle.merge(
                  style: const TextStyle(color: Colors.white),
                  child: SafeArea(
                    child: Padding(
                      padding: EdgeInsets.all(compact ? 8 : 24),
                      child: Column(
                        children: [
                          top,
                          Expanded(
                            child: Stack(
                              children: [
                                Center(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: transport,
                                  ),
                                ),
                                if (widget.panel != PlayerSidePanel.none &&
                                    panel != null)
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: SizedBox(
                                      width: box.maxWidth < 440
                                          ? box.maxWidth
                                          : 360,
                                      child: Material(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.surface.withAlpha(245),
                                        borderRadius: BorderRadius.circular(16),
                                        clipBehavior: Clip.antiAlias,
                                        child: Column(
                                          children: [
                                            ListTile(
                                              title: Text(
                                                widget.panel ==
                                                        PlayerSidePanel.episodes
                                                    ? 'Episodes'
                                                    : 'Movie Queue',
                                              ),
                                              trailing: _button(
                                                'Close panel',
                                                Icons.close,
                                                () => widget.onPanelChanged(
                                                  PlayerSidePanel.none,
                                                ),
                                              ),
                                            ),
                                            Expanded(child: panel),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          // At short heights the bar scrolls rather than
                          // overflowing vertically.
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: box.maxHeight * .42,
                            ),
                            child: SingleChildScrollView(child: bottom),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    },
  );
}
