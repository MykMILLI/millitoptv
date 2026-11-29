import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/auto_weather.dart';
import '../../theme/millitop_visual_theme.dart';
import '../../widgets/millitop_focusable.dart';
import '../../widgets/rotating_welcome_message.dart';
import '../live_weather_card.dart';

/// The top of Home: who's watching and a warm hello on the left; the
/// weather and the clock, small and calm, on the right.
class HomeWelcomeBar extends StatefulWidget {
  const HomeWelcomeBar({
    super.key,
    required this.profileId,
    required this.profileName,
    required this.greeting,
    required this.time,
    required this.date,
    required this.compact,
    this.welcomeSayingIndex = 0,
    this.weather,
  });

  final int profileId;
  final String profileName;
  final String greeting;
  final String time;
  final String date;
  final bool compact;
  final int welcomeSayingIndex;

  /// For tests; Home creates its own.
  final AutoWeatherController? weather;

  @override
  State<HomeWelcomeBar> createState() => _HomeWelcomeBarState();
}

class _HomeWelcomeBarState extends State<HomeWelcomeBar> {
  late AutoWeatherController _weather;
  late bool _ownsWeather;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    _ownsWeather = widget.weather == null;
    _weather =
        widget.weather ?? AutoWeatherController(profileId: widget.profileId);
    _weather.addListener(_changed);
    unawaited(_weather.initialize());
  }

  void _detach() {
    _weather.removeListener(_changed);
    if (_ownsWeather) _weather.dispose();
  }

  @override
  void didUpdateWidget(covariant HomeWelcomeBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profileId != widget.profileId ||
        oldWidget.weather != widget.weather) {
      _detach();
      _attach();
    }
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _openWeather() => showDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              LiveWeatherCard(
                profileId: widget.profileId,
                controller: _weather,
              ),
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final compact = widget.compact;
    final name = widget.profileName.trim();
    final forecast = _weather.hasUsableForecast ? _weather.forecast : null;

    final hello = Row(
      children: [
        if (name.isNotEmpty) ...[
          CircleAvatar(
            radius: compact ? 20 : 26,
            backgroundColor: tokens.accentColor,
            child: Text(
              name.characters.first.toUpperCase(),
              style: TextStyle(
                fontSize: compact ? 18 : 22,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          SizedBox(width: compact ? 10 : 16),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.greeting,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 20 : 28,
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(
                height: compact ? 22 : 26,
                child: RotatingWelcomeMessage(
                  initialIndex: widget.welcomeSayingIndex,
                  style: TextStyle(
                    fontSize: compact ? 14 : 16,
                    color: tokens.mutedColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    final weather = MillitopFocusable(
      key: const ValueKey('home-weather'),
      borderRadius: 16,
      focusScale: 1.03,
      semanticLabel: forecast == null
          ? 'Weather settings'
          : 'Weather: ${forecast.temperature.round()} degrees, ${forecast.condition}',
      onPressed: () => unawaited(_openWeather()),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              forecast == null ? Icons.cloud_outlined : Icons.wb_cloudy_outlined,
              color: tokens.mutedColor,
              size: compact ? 22 : 28,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  forecast == null
                      ? 'Weather'
                      : '${forecast.temperature.round()}°${forecast.unit}',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 17 : 24,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: compact ? 120 : 200),
                  child: Text(
                    forecast?.condition ??
                        (_weather.busy ? 'Checking…' : 'Set up'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 12 : 15,
                      color: tokens.mutedColor,
                    ),
                  ),
                ),
              ],
              ),
            ),
          ],
        ),
      ),
    );

    final clock = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.time,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            fontSize: compact ? 22 : 34,
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(
          widget.date.toUpperCase(),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: compact ? 11 : 15,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.6,
            color: tokens.mutedColor,
          ),
        ),
      ],
    );

    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          hello,
          const SizedBox(height: 10),
          Row(
            children: [
              // Weather takes whatever room the clock leaves; never overflows.
              Expanded(
                child: Align(alignment: Alignment.centerLeft, child: weather),
              ),
              const SizedBox(width: 12),
              // The clock keeps at most ~55% of a phone row; its date line
              // shortens with an ellipsis on the narrowest phones.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * 0.55,
                ),
                child: clock,
              ),
            ],
          ),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: hello),
        const SizedBox(width: 24),
        weather,
        Container(
          width: 1,
          height: 46,
          margin: const EdgeInsets.symmetric(horizontal: 22),
          color: Colors.white.withAlpha(40),
        ),
        clock,
      ],
    );
  }
}
