import 'dart:async';

import 'package:flutter/material.dart';

import '../services/cast/cast_service.dart';

/// The standard Cast button: sits in line with a screen's other action
/// buttons, shows the connected state, and opens the device picker (or the
/// casting controls once connected).
///
/// Shown on phones, tablets, Android TV and Chromium browsers. Hidden only
/// where casting is impossible (desktop apps, iOS, other browsers). If Cast
/// failed to start the button stays, and tapping it retries and says why.
///
/// [requestBuilder] describes what to send when the person picks a device,
/// for example a whole music queue. Without it, whatever this device is
/// playing right now is sent.
class CastButton extends StatelessWidget {
  const CastButton({
    super.key,
    this.requestBuilder,
    this.color,
    this.iconSize,
    this.padding,
  });

  final CastRequest? Function()? requestBuilder;
  final Color? color;
  final double? iconSize;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final service = CastService.instance;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        if (!service.supported) {
          return const SizedBox.shrink();
        }
        final connected = service.connected;
        final accent = Theme.of(context).colorScheme.primary;
        return IconButton(
          key: const ValueKey('cast-button'),
          tooltip: connected
              ? 'Casting to ${service.deviceName ?? 'device'}'
              : 'Cast',
          iconSize: iconSize,
          padding: padding,
          color: connected ? accent : color,
          icon: Icon(connected ? Icons.cast_connected : Icons.cast),
          onPressed: () => unawaited(handleCastPress(context, requestBuilder)),
        );
      },
    );
  }
}

/// What pressing Cast does: controls when connected, otherwise pick a device
/// (the browser's own dialog on web). Also used by TV remote menus that have
/// a text action instead of an icon.
Future<void> handleCastPress(
  BuildContext context,
  CastRequest? Function()? requestBuilder,
) {
  final service = CastService.instance;
  if (service.connected) {
    return showCastControls(context);
  }
  if (service.enabled && service.usesNativePicker) {
    // The browser's dialog must open straight from this click.
    return _castWithBrowserPicker(context, requestBuilder);
  }
  if (service.enabled) {
    return showCastDevicePicker(context, requestBuilder);
  }
  return _startThenPick(context, requestBuilder);
}

/// Cast could not start earlier: try again, and say why if it still can't.
Future<void> _startThenPick(
  BuildContext context,
  CastRequest? Function()? requestBuilder,
) async {
  final service = CastService.instance;
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.showSnackBar(
    const SnackBar(
      content: Text('Starting Cast...'),
      duration: Duration(seconds: 2),
    ),
  );
  final ready = await service.ensureReady();
  messenger?.hideCurrentSnackBar();
  if (!ready) {
    messenger?.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 8),
        content: Text(
          'Cast could not start on this device'
          '${service.initError == null ? '.' : ': ${service.initError}'}',
        ),
      ),
    );
    return;
  }
  if (!context.mounted) {
    return;
  }
  if (service.usesNativePicker) {
    // A browser only opens its dialog from a fresh click; ask for one.
    messenger?.showSnackBar(
      const SnackBar(content: Text('Cast is ready. Press the Cast button again.')),
    );
    return;
  }
  await showCastDevicePicker(context, requestBuilder);
}

/// Browser build: the browser's own device dialog, then cast.
Future<void> _castWithBrowserPicker(
  BuildContext context,
  CastRequest? Function()? requestBuilder,
) async {
  final service = CastService.instance;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final ok = await service.castWithNativePicker(request: requestBuilder?.call());
  final message = service.error;
  if (!ok && message != null) {
    service.clearError();
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }
}

/// Device picker bottom sheet.
Future<void> showCastDevicePicker(
  BuildContext context,
  CastRequest? Function()? requestBuilder,
) async {
  final service = CastService.instance;
  unawaited(service.startDiscovery());
  final messenger = ScaffoldMessenger.maybeOf(context);
  final picked = await showModalBottomSheet<CastDeviceInfo>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _DevicePickerSheet(),
  );
  unawaited(service.stopDiscovery());
  if (picked == null) {
    return;
  }
  final ok = await service.connectAndCast(
    picked,
    request: requestBuilder?.call(),
  );
  if (!ok) {
    final message = service.error ?? 'Couldn\'t cast to ${picked.name}.';
    service.clearError();
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }
}

class _DevicePickerSheet extends StatefulWidget {
  const _DevicePickerSheet();

  @override
  State<_DevicePickerSheet> createState() => _DevicePickerSheetState();
}

class _DevicePickerSheetState extends State<_DevicePickerSheet> {
  bool _slow = false;
  Timer? _slowTimer;
  late final Stream<List<CastDeviceInfo>> _devices =
      CastService.instance.devices;

  @override
  void initState() {
    super.initState();
    _slowTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) {
        setState(() => _slow = true);
      }
    });
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text('Cast to', style: theme.textTheme.titleLarge),
          ),
          Flexible(
            child: ListenableBuilder(
              listenable: CastService.instance,
              builder: (context, _) => StreamBuilder<List<CastDeviceInfo>>(
              stream: _devices,
              initialData: CastService.instance.lastDevices,
              builder: (context, snapshot) {
                final devices = snapshot.data ?? const <CastDeviceInfo>[];
                if (devices.isEmpty && CastService.instance.localNetworkDenied) {
                  return const Padding(
                    padding: EdgeInsets.fromLTRB(24, 16, 24, 32),
                    child: Text(
                      'Allow \u201cNearby devices\u201d access for MILLITOP TV in '
                      'Settings so it can find your TV or speaker, then try '
                      'again.',
                    ),
                  );
                }
                if (devices.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
                    child: Row(
                      children: [
                        if (!_slow)
                          const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        if (!_slow) const SizedBox(width: 16),
                        Expanded(
                          child: Text(
                            _slow
                                ? 'No devices found. Make sure your phone and '
                                      'the TV or speaker are on the same Wi‑Fi.'
                                : 'Looking for devices…',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  );
                }
                return ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 16),
                  children: [
                    for (final device in devices)
                      ListTile(
                        leading: Icon(_iconFor(device)),
                        title: Text(device.name),
                        subtitle: device.model == null
                            ? null
                            : Text(device.model!),
                        onTap: () => Navigator.of(context).pop(device),
                      ),
                  ],
                );
              },
            ),
            ),
          ),
        ],
      ),
    );
  }

  IconData _iconFor(CastDeviceInfo device) {
    final model = (device.model ?? '').toLowerCase();
    if (model.contains('home') ||
        (model.contains('nest') && !model.contains('hub')) ||
        model.contains('audio') ||
        model.contains('speaker')) {
      return Icons.speaker;
    }
    return Icons.tv;
  }
}

/// Transport controls for the active Cast session.
Future<void> showCastControls(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _CastControlsSheet(),
  );
}

class _CastControlsSheet extends StatefulWidget {
  const _CastControlsSheet();

  @override
  State<_CastControlsSheet> createState() => _CastControlsSheetState();
}

class _CastControlsSheetState extends State<_CastControlsSheet> {
  bool _closing = false;

  void _close() {
    if (_closing || !mounted) {
      return;
    }
    _closing = true;
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    }
  }

  String _time(Duration d) {
    final s = d.inSeconds < 0 ? 0 : d.inSeconds;
    final mm = ((s ~/ 60) % 60).toString().padLeft(2, '0');
    final ss = (s % 60).toString().padLeft(2, '0');
    return s >= 3600 ? '${s ~/ 3600}:$mm:$ss' : '${s ~/ 60}:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final service = CastService.instance;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        if (!service.connected && !_closing) {
          // The session ended (from here or the receiver): close the sheet once.
          WidgetsBinding.instance.addPostFrameCallback((_) => _close());
        }
        final item = service.current;
        final playing = service.playback == CastPlayback.playing ||
            service.playback == CastPlayback.buffering;
        final total = item?.duration ?? Duration.zero;
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.cast_connected, color: theme.colorScheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Casting to ${service.deviceName ?? 'device'}',
                      style: theme.textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (item == null)
                Text(
                  'Start something to play it on this device.',
                  style: theme.textTheme.bodyMedium,
                )
              else ...[
                Text(
                  item.title,
                  style: theme.textTheme.titleLarge,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if ((item.subtitle ?? '').trim().isNotEmpty)
                  Text(
                    item.subtitle!,
                    style: theme.textTheme.bodyMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                const SizedBox(height: 8),
                if (!item.live && total > Duration.zero)
                  ValueListenableBuilder<Duration>(
                    valueListenable: service.position,
                    builder: (context, position, _) {
                      final clamped = position > total ? total : position;
                      return Row(
                        children: [
                          Text(_time(clamped)),
                          Expanded(
                            child: Slider(
                              value: clamped.inMilliseconds.toDouble(),
                              max: total.inMilliseconds.toDouble(),
                              onChanged: (value) => service.seekTo(
                                Duration(milliseconds: value.round()),
                              ),
                            ),
                          ),
                          Text(_time(total)),
                        ],
                      );
                    },
                  )
                else if (item.live)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text('LIVE', style: theme.textTheme.labelLarge),
                  ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: 'Previous',
                      iconSize: 32,
                      onPressed: item.live ? null : service.skipPrevious,
                      icon: const Icon(Icons.skip_previous),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: playing ? 'Pause' : 'Play',
                      iconSize: 40,
                      padding: const EdgeInsets.all(12),
                      onPressed: service.togglePlayPause,
                      icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Next',
                      iconSize: 32,
                      onPressed: service.hasNext ? service.skipNext : null,
                      icon: const Icon(Icons.skip_next),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: () async {
                    await service.stopCasting();
                    _close();
                  },
                  icon: const Icon(Icons.cast),
                  label: const Text('Stop casting'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
