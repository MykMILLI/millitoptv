import 'package:millitop_tv/services/playback_performance.dart';
import 'package:millitop_tv/widgets/net_image.dart';
import 'features/millitop_ai/mavae_host.dart';
import 'widgets/cast_button.dart';
import 'services/cast/cast_service.dart';
import 'screens/watch_party_panel.dart';
import 'screens/sports_schedule_screen.dart';
import 'widgets/sports_scoreboards.dart';
import 'services/sports_service.dart';
import 'services/hub_calls.dart';
import 'widgets/hub_alerts_layer.dart';
import 'screens/overnight_window_guard.dart';
import 'services/sleep_mode.dart';
import 'services/web_proxy.dart';
import 'services/web_update_checker.dart';
import 'services/home_preferences.dart';
import 'services/profile_sync.dart';
import 'screens/sleep_mode_panel.dart';
import 'screens/home_app_tiles.dart';
import 'screens/global_search_screen.dart';
import 'screens/home/home_search_hero.dart';
import 'screens/home/home_welcome_bar.dart';
import 'screens/home/home_picks_row.dart';
import 'services/preview_playback.dart';
import 'screens/household_logins_card.dart';
import 'screens/live_tv_media_screen.dart';
import 'widgets/launcher_sidebar.dart';
import 'widgets/tv_density_scale.dart';
import 'services/service_features.dart';
import 'widgets/mobile_shell.dart';
import 'screens/app_settings_screen.dart';
import 'screens/customer_account_panel.dart';
import 'services/household_billing.dart';
import 'services/billing_checkout.dart';
import 'services/billing_notice_coordinator.dart';
import 'services/billing_notice_store.dart';
import 'services/billing_models.dart';
import 'services/web_app_catalog.dart';
import 'widgets/launcher_footer.dart';
import 'screens/media_library_home.dart';
import 'screens/playlists_screen.dart';
import 'store/store_job.dart';
import 'services/app_updates.dart';
import 'screens/app_update_overlay.dart';
import 'screens/live_weather_card.dart';
import 'services/remote_inbox.dart';
import 'screens/message_inbox.dart';
import 'services/device_connection.dart';
import 'services/live_tv_control.dart';
import 'screens/device_setup_screen.dart';
import 'profiles/profile_gate.dart';
import 'services/exit_report.dart';
import 'services/perf_monitor.dart';
import 'services/pip_playback.dart';
import 'services/music_mini_player.dart';
import 'services/audio_background_service.dart';
import 'services/deep_link_service.dart';
import 'services/platform_shortcuts_service.dart';
import 'services/android_tv_platform.dart';
import 'widgets/tv_input_scope.dart';
import 'widgets/global_pip_overlay.dart';
import 'widgets/home_hub_button.dart';
import 'widgets/billing_notice_dialog.dart';
import 'services/shared_family_album_service.dart';
import 'services/media_catalog_warmup.dart';
import 'screens/music_screen.dart';
import 'screens/podcasts_screen.dart';
import 'screens/mavae_stories_screen.dart';
import 'services/podcast_playback.dart';
import 'services/sleep_sounds_controller.dart';
import 'services/sound/nfc_tags.dart';
import 'services/sound/sound_hub_client.dart';
import 'screens/rooms_screen.dart';
import 'widgets/podcast_player_bar.dart';
import 'screens/live_tv_screen.dart';
import 'screens/youtube_screen.dart';
import 'theme/millitop_visual_theme.dart';
import 'services/app_log.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'package:flutter/material.dart';
import 'widgets/rotating_welcome_message.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

Future<void> main() async {
  // Every uncaught error (framework, platform channel, async zone) lands in
  // the app log with a fix hint, so troubleshooting starts in
  // Settings > Diagnostics instead of guessing.
  await runZonedGuarded(_main, (error, stack) {
    AppLog.error(
      LogCategory.app,
      'Uncaught async error',
      error: error,
      stackTrace: stack,
    );
  });
}

Future<void> _main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // First, so Android Auto (which may start the app in the background with
  // the phone locked) gets its media session as soon as possible.
  unawaited(initializeAudioBackgroundService());
  final previousFlutterError = FlutterError.onError;
  FlutterError.onError = (details) {
    AppLog.error(
      LogCategory.app,
      'Flutter error${details.library == null ? '' : ' in ${details.library}'}',
      error: details.exception,
      stackTrace: details.stack,
      details: {
        if (details.context != null) 'context': details.context.toString(),
      },
    );
    previousFlutterError?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    AppLog.error(
      LogCategory.app,
      'Uncaught platform error',
      error: error,
      stackTrace: stack,
    );
    return true;
  };
  await AppLog.instance.init();
  unawaited(_describeAppForLog());
  unawaited(ExitReport.reportPreviousRun());
  AppLog.instance.uploader = _uploadTelemetry;
  if (kIsWeb) {
    WebUpdateChecker.instance.start();
    WebProxy.instance.tokenProvider = () async {
      await DeviceConnection.instance.start();
      return DeviceConnection.instance.proxyDeviceToken;
    };
  }
  final desktopWindowMode =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);
  if (desktopWindowMode) {
    await windowManager.ensureInitialized();
  }

  await AndroidTvPlatform.instance.initialize();
  // After TV detection, so a TV remote gets the same Cast button.
  unawaited(CastService.instance.initialize());
  runApp(const MillitopApp());
  PerfMonitor.instance.start();
  unawaited(DeviceConnection.instance.start());
  unawaited(WebAppCatalog.instance.start());
  if (!kIsWeb) {
    unawaited(AppUpdates.instance.start());
  }
  unawaited(DeepLinkService.instance.start());
  unawaited(PlatformShortcutsService.instance.start());

  if (desktopWindowMode) {
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        title: 'MILLITOP TV',
        titleBarStyle: TitleBarStyle.hidden,
      ),
      () async {
        await windowManager.setTitleBarStyle(
          TitleBarStyle.hidden,
          windowButtonVisibility: false,
        );
        await windowManager.setFullScreen(true);
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }

  try {
    await RemoteInbox.instance.start();
  } catch (error) {
    debugPrint('Admin inbox initialization failed: $error');
  }
}

Color get background => MillitopThemeController.instance.current.background;
Color get panel => MillitopThemeController.instance.current.surfaceVariant;
Color get accent => MillitopThemeController.instance.current.accent;
Color get muted => MillitopThemeController.instance.current.muted;

class HoverLift extends StatefulWidget {
  final Widget child;
  final double lift;
  final double scale;
  const HoverLift({
    super.key,
    required this.child,
    this.lift = 0.02,
    this.scale = 1.012,
  });

  @override
  State<HoverLift> createState() => _HoverLiftState();
}

class _HoverLiftState extends State<HoverLift> {
  bool hovering = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => hovering = true),
      onExit: (_) => setState(() => hovering = false),
      child: AnimatedSlide(
        duration: const Duration(milliseconds: 170),
        curve: Curves.easeOutCubic,
        offset: hovering ? Offset(0, -widget.lift) : Offset.zero,
        child: AnimatedScale(
          duration: const Duration(milliseconds: 170),
          curve: Curves.easeOutCubic,
          scale: hovering ? widget.scale : 1,
          child: widget.child,
        ),
      ),
    );
  }
}

Future<void> _describeAppForLog() async {
  try {
    final info = await PackageInfo.fromPlatform();
    AppLog.instance.appVersion = '${info.version}+${info.buildNumber}';
  } catch (_) {}
  // What this device is (model, Android version, memory, CPU), so Device logs in the
  // dashboard can say "NVIDIA SHIELD Android TV, 3 GB" next to its crashes and slow screens.
  var device = <String, Object?>{};
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      final raw = await const MethodChannel(
        'millitop/android_tv',
      ).invokeMethod<Map<Object?, Object?>>('deviceInfo');
      device = {for (final e in (raw ?? const {}).entries) '${e.key}': e.value};
    } catch (_) {}
  }
  AppLog.info(
    LogCategory.app,
    'App started',
    details: {
      'version': AppLog.instance.appVersion,
      'platform': AppLog.instance.platform,
      ...device,
    },
  );
}

/// Sends redacted warnings, errors, audit and usage events to the dashboard
/// (opt-out in Settings > Diagnostics). Skipped when the device is not paired.
Future<void> _uploadTelemetry(List<Map<String, Object?>> batch) async {
  final connection = DeviceConnection.instance;
  if (connection.connectionKey.isEmpty || !connection.isConnected) {
    throw StateError('Device not paired');
  }
  await connection.postDevice('/api/device/telemetry', {
    'sessionId': AppLog.instance.sessionId,
    'appVersion': AppLog.instance.appVersion,
    'platform': AppLog.instance.platform,
    'events': batch,
  }, expectedConnection: connection.connectionKey);
}

final AppLogNavigatorObserver appLogNavigatorObserver =
    AppLogNavigatorObserver();

class MillitopApp extends StatefulWidget {
  const MillitopApp({super.key});

  @override
  State<MillitopApp> createState() => _MillitopAppState();
}

class _MillitopAppState extends State<MillitopApp> {
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: MillitopThemeController.instance,
      builder: (context, _) => MaterialApp(
        navigatorKey: overnightNavigatorKey,
        navigatorObservers: [
          appLogNavigatorObserver,
          PreviewPlayback.routeObserver,
        ],
        title: 'MILLITOP TV',
        debugShowCheckedModeBanner: false,
        builder: (context, child) => TvDensityScale(
          child: Listener(
          onPointerDown: (_) => DeviceConnection.instance.noteInteraction(),
          onPointerHover: (_) => DeviceConnection.instance.noteInteraction(),
          onPointerSignal: (_) => DeviceConnection.instance.noteInteraction(),
          child: TvInputScope(
            onInteraction: DeviceConnection.instance.noteInteraction,
            child: OvernightWindowGuard(
              child: AppPipOverlay(
                onExpand: (session) async {
                  final navigator = overnightNavigatorKey.currentState;
                  if (navigator == null) {
                    return;
                  }
                  final restore = session.restore;
                  if (restore != null) {
                    if (session.restoreReopens) {
                      await PipPlaybackController.instance.close();
                    } else {
                      PipPlaybackController.instance.release(session);
                    }
                    await navigator.push<Object?>(
                      MaterialPageRoute<Object?>(builder: (_) => restore()),
                    );
                    return;
                  }
                  await navigator.push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => _PipExpandedScreen(session: session),
                    ),
                  );
                },
                child: HubAlertsLayer(
                child: WatchPartyOverlay(
                  child: AppUpdateOverlay(
                    child: WebUpdateBanner(
                      child: _DarkScreenHost(
                        child: child ?? const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
                ),
              ),
            ),
          ),
          ),
        ),
        theme: MillitopThemeController.instance.materialTheme,
        home: ProfileGate(
          kidsExtras: {
            'liveTv': (context, id) => LiveTvScreen(profileId: id),
            'youtube': (context, id) => YouTubeScreen(profileId: id),
            'podcasts': (context, id) => PodcastsScreen(profileId: id),
          },
          builder: (profile) => MavaeHost(
            key: ValueKey('mavae-profile-${profile.id}'),
            profileId: profile.id,
            child: Launcher(key: ValueKey(profile.id), profileId: profile.id),
          ),
        ),
      ),
    );
  }
}

/// The dark-screen cover sits above every page (players included), so when the
/// viewing timer ends the screen really goes black, not just the Home page.
class _DarkScreenHost extends StatelessWidget {
  const _DarkScreenHost({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        ListenableBuilder(
          listenable: SleepMode.instance,
          builder: (context, _) {
            if (!SleepMode.instance.darkScreenModeEnabled) {
              return const SizedBox.shrink();
            }
            return Positioned.fill(
              child: Material(
                color: Colors.black,
                child: SafeArea(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: FilledButton.tonalIcon(
                        onPressed: () =>
                            SleepMode.instance.setDarkScreenMode(false),
                        icon: const Icon(Icons.visibility_outlined),
                        label: const Text('Exit dark-screen mode'),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Set by the Home screen while the TV music mini player is on screen. The mini
/// player floats above the page, so the remote needs an explicit way into it.
FocusNode? miniPlayerEntryNode;

/// Moves remote focus into the mini player. Returns false when it isn't showing.
bool focusMiniPlayer() {
  final node = miniPlayerEntryNode;
  if (node == null || node.context == null || !node.canRequestFocus) {
    return false;
  }
  node.requestFocus();
  return true;
}

class TvButton extends StatefulWidget {
  final String label;
  final IconData? icon;
  final VoidCallback onPressed;
  final bool autofocus;
  final bool selected;
  final double height;
  final Color? iconColor;
  final String? imageAsset;

  const TvButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.autofocus = false,
    this.selected = false,
    this.height = 64,
    this.iconColor,
    this.imageAsset,
  });

  @override
  State<TvButton> createState() => _TvButtonState();
}

class _TvButtonState extends State<TvButton> {
  bool focused = false;
  bool hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final tvFocused = AndroidTvPlatform.instance.isTv && focused;
    return Semantics(
      button: true,
      label: widget.label,
      child: Focus(
        autofocus: widget.autofocus,
        onFocusChange: (value) {
          setState(() => focused = value);
          if (value) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                Scrollable.ensureVisible(
                  context,
                  duration: const Duration(milliseconds: 180),
                );
              }
            });
          }
        },
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }

          DeviceConnection.instance.noteInteraction();
          final key = event.logicalKey;

          final directions = <LogicalKeyboardKey, TraversalDirection>{
            LogicalKeyboardKey.arrowUp: TraversalDirection.up,
            LogicalKeyboardKey.arrowDown: TraversalDirection.down,
            LogicalKeyboardKey.arrowLeft: TraversalDirection.left,
            LogicalKeyboardKey.arrowRight: TraversalDirection.right,
          };

          final direction = directions[key];

          if (direction != null) {
            final moved = node.focusInDirection(direction);
            // Pressing Down at the bottom edge of the page drops into the
            // mini player, which floats above the page and has no other path.
            if (!moved &&
                direction == TraversalDirection.down &&
                AndroidTvPlatform.instance.isTv) {
              focusMiniPlayer();
            }
            return KeyEventResult.handled;
          }

          if (key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.numpadEnter ||
              key == LogicalKeyboardKey.space ||
              key == LogicalKeyboardKey.select ||
              (AndroidTvPlatform.instance.isTv &&
                  key == LogicalKeyboardKey.gameButtonA)) {
            if (event is KeyDownEvent) {
              widget.onPressed();
            }
            return KeyEventResult.handled;
          }

          return KeyEventResult.ignored;
        },
        child: Builder(
          builder: (buttonContext) => MouseRegion(
            onEnter: (_) => setState(() => hovered = true),
            onExit: (_) => setState(() => hovered = false),
            child: AnimatedSlide(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              offset: hovered ? const Offset(0, -0.03) : Offset.zero,
              child: AnimatedScale(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                scale: hovered ? 1.012 : 1,
                child: GestureDetector(
                  onTap: () {
                    Focus.of(buttonContext).requestFocus();
                    widget.onPressed();
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    height: widget.height,
                    padding: EdgeInsets.symmetric(
                      horizontal: AndroidTvPlatform.instance.isTv ? 10 : 20,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: focused
                          ? tokens.selectedSurface
                          : widget.selected
                          ? tokens.panelColor.withAlpha(222)
                          : panel,
                      borderRadius: BorderRadius.circular(tokens.buttonRadius),
                      border: Border.all(
                        color: tvFocused
                            ? Colors.white
                            : (focused || hovered)
                            ? tokens.accentColor
                            : Colors.transparent,
                        width: 3,
                      ),
                      boxShadow: (focused || hovered)
                          ? [
                              BoxShadow(
                                color: tokens.accentColor.withAlpha(34),
                                blurRadius: 20,
                              ),
                            ]
                          : [],
                    ),
                    child: widget.height > 110
                        ? Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (widget.icon != null) ...[
                                widget.imageAsset == null
                                    ? Icon(
                                        widget.icon,
                                        size: 48,
                                        color:
                                            widget.iconColor ??
                                            tokens.accentColor,
                                      )
                                    : Image.asset(
                                        widget.imageAsset!,
                                        width: 58,
                                        height: 58,
                                        fit: BoxFit.contain,
                                        filterQuality: FilterQuality.high,
                                        errorBuilder: (context, error, stack) =>
                                            Icon(
                                              widget.icon,
                                              size: 48,
                                              color:
                                                  widget.iconColor ??
                                                  tokens.accentColor,
                                            ),
                                      ),
                                const SizedBox(height: 18),
                              ],
                              Text(
                                widget.label,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 23,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          )
                        : Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (widget.icon != null) ...[
                                Icon(
                                  widget.icon,
                                  color: widget.iconColor ?? tokens.accentColor,
                                ),
                                const SizedBox(width: 10),
                              ],
                              // Shrink long labels to fit instead of cutting
                              // them off ("Recordings", "Playlist"...).
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    widget.label,
                                    maxLines: 1,
                                    style: const TextStyle(fontSize: 19),
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class Launcher extends StatefulWidget {
  final int profileId;

  const Launcher({super.key, required this.profileId});

  @override
  State<Launcher> createState() => _LauncherState();
}

class _LauncherState extends State<Launcher>
    with SingleTickerProviderStateMixin {
  static const bool _sharedFamilyAlbumEnabled = false;
  // Stable page IDs: Account remains 3 and DVR remains 2.
  final pages = [
    'Home',
    'Discover',
    'Recordings',
    'Account',
    'Messages',
    'Playlist',
  ];
  int _navigationPageAt(int index) => const [0, 1, 5, 2, 3, 4][index];
  void _closeProfilePip() {
    final previous = PipPlaybackController.instance.session;
    if (previous == null) {
      return;
    }
    scheduleMicrotask(() {
      if (identical(PipPlaybackController.instance.session, previous)) {
        unawaited(PipPlaybackController.instance.close());
      }
    });
  }

  /// Web app: choose the installer to download. The addresses always point at
  /// the newest published build.
  Future<void> _openDownloadApp() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Download the MILLITOP TV app'),
        children: [
          ListTile(
            autofocus: true,
            leading: const Icon(Icons.desktop_windows_outlined),
            title: const Text('Windows'),
            subtitle: const Text('Installer for Windows 10 and 11'),
            onTap: () => Navigator.of(dialogContext).pop('windows'),
          ),
          ListTile(
            leading: const Icon(Icons.android),
            title: const Text('Android phone, tablet or TV'),
            subtitle: const Text('APK (allow installs from your browser)'),
            onTap: () => Navigator.of(dialogContext).pop('android'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    await launchUrl(
      Uri.base.resolve('/api/app-download/$choice'),
      webOnlyWindowName: '_blank',
    );
  }

  final liveTvControl = LiveTvControlService();
  int page = 0;
  DateTime now = DateTime.now();
  Timer? clock;
  Timer? serviceAccessPoll;
  late final AnimationController musicMiniSpinController;
  bool serviceLocked = false;
  Set<String> _hiddenApps = const {};
  String serviceLockReason = '';
  final HouseholdBillingController _billingController =
      HouseholdBillingController();
  final BillingCheckout _billingCheckout = SystemBillingCheckout();
  late final BillingNoticeCoordinator _billingNotices =
      BillingNoticeCoordinator(
        controller: _billingController,
        store: BillingNoticeStore(),
      );
  bool _billingNoticeDialogOpen = false;
  bool _billingPaymentOpening = false;
  Offset pipMiniPlayerOffset = const Offset(0, 0);
  StreamSubscription<String>? shortcutSub;
  StreamSubscription<DeepLinkAction>? deepLinkSub;
  Timer? welcomeFadeTimer;
  Timer? welcomeRemoveTimer;
  bool showWelcomeSplash = true;
  bool welcomeVisible = true;
  int welcomeSayingIndex = RotatingWelcomeMessage.nextInitialIndex();
  bool showLoginActionOverlay = false;
  bool showMusicMiniQueuePanel = false;
  int _handledSleepPromptId = 0;
  bool _sleepPromptVisible = false;
  final TextEditingController musicMiniSearch = TextEditingController();
  // Entry point for the remote: lets the D-pad / Menu key jump into the TV mini player.
  final FocusNode _miniPlayFocus = FocusNode(debugLabel: 'mini-player-play');
  DateTime? loginPromptSnoozeUntilUtc;
  bool loginOverlayDismissed = false;
  SharedFamilyAlbumSettings sharedFamilyAlbumSettings =
      const SharedFamilyAlbumSettings();
  List<SharedFamilyAsset> sharedFamilyAssets = const [];
  int sharedFamilyIndex = 0;
  bool sharedFamilyPlaying = true;
  bool sharedFamilyVideoMuted = true;
  String? sharedFamilyStatus;
  Timer? sharedFamilyTimer;
  Player? sharedFamilyPlayer;
  VideoController? sharedFamilyVideoController;
  final List<StreamSubscription<dynamic>> sharedFamilySubscriptions = [];
  Future<void> _loadHomePreferences() async {
    try {
      final prefs = HomePreferences();
      await prefs.setLastActiveProfileId(widget.profileId);
      AppLog.instance.profileId = widget.profileId;
      AppLog.audit('Profile opened', details: {'profileId': widget.profileId});
      final savedThemeId = MillitopThemeController.fromStorage(
        await prefs.visualTheme(widget.profileId),
      );
      loginPromptSnoozeUntilUtc = await prefs.launcherPromptSnoozeUntil(
        widget.profileId,
      );
      if (_sharedFamilyAlbumEnabled) {
        sharedFamilyAlbumSettings = await prefs.sharedFamilyAlbumSettings(
          widget.profileId,
        );
      }
      MillitopThemeController.instance.setTheme(savedThemeId);
      // A theme chosen on another device repaints this screen once synced.
      HomePreferences.themeApplied = (profile, themeId) {
        if (profile == widget.profileId && mounted) {
          MillitopThemeController.instance.setTheme(
            MillitopThemeController.fromStorage(themeId),
          );
        }
      };
      if (_sharedFamilyAlbumEnabled) {
        await _refreshSharedFamilyAssets();
      } else {
        sharedFamilyAssets = const [];
        sharedFamilyStatus = null;
      }
      if (mounted) {
        setState(() {});
        _evaluateLoginActionOverlay();
      }
      unawaited(
        MediaCatalogWarmupService.instance.warmProfile(widget.profileId),
      );
      unawaited(
        MediaCatalogWarmupService.instance.warmChannels(widget.profileId),
      );
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _billingNotices.onProfileChanged(widget.profileId);
    // Home Hub notifications and family calls for this profile's person (HubAlertsLayer shows them).
    unawaited(HubCalls.instance.setProfile(widget.profileId));
    musicMiniSpinController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    );
    MusicMiniPlayerService.instance.addListener(_onMusicMiniStateChanged);
    miniPlayerEntryNode = _miniPlayFocus;
    ServiceFeatures.instance.addListener(_onServiceFeaturesChanged);
    unawaited(ServiceFeatures.instance.load());
    unawaited(_loadHomePreferences());
    DeviceConnection.instance.status.addListener(_onConnectionStatusChanged);
    unawaited(
      DeviceConnection.instance.start().then(
        (_) => SoundHubClient.instance.start(),
      ),
    );
    DeviceConnection.instance.homeHub.addListener(_onHomeHubChanged);
    unawaited(_refreshServiceAccess());
    unawaited(_refreshBillingNotices());
    clock = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => now = DateTime.now());
    });
    serviceAccessPoll = Timer.periodic(const Duration(seconds: 45), (_) {
      unawaited(_refreshServiceAccess());
      unawaited(_refreshBillingNotices());
    });
    shortcutSub = PlatformShortcutsService.instance.actions.listen(
      _handleShortcutAction,
    );
    SleepMode.instance.addListener(_onSleepModeChanged);
    deepLinkSub = DeepLinkService.instance.actions.listen(
      _handleDeepLinkAction,
    );
    final pendingLink = DeepLinkService.instance.takePending();
    if (pendingLink != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _handleDeepLinkAction(pendingLink);
        }
      });
    }
    RemoteInbox.instance.notices.addListener(_onInboxUpdated);
    unawaited(_loadHiddenApps());
    welcomeFadeTimer = Timer(const Duration(milliseconds: 1650), () {
      if (mounted) {
        setState(() => welcomeVisible = false);
      }
    });
    welcomeRemoveTimer = Timer(const Duration(milliseconds: 2350), () {
      if (mounted) {
        setState(() => showWelcomeSplash = false);
        _evaluateLoginActionOverlay();
      }
    });
  }

  @override
  void didUpdateWidget(covariant Launcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profileId != widget.profileId) {
      _closeProfilePip();
      welcomeSayingIndex = RotatingWelcomeMessage.nextInitialIndex();
      unawaited(_loadHomePreferences());
      _billingNotices.onProfileChanged(widget.profileId);
      _billingController.invalidate('Profile changed. Account data cleared.');
      unawaited(_refreshBillingNotices());
    }
  }

  @override
  void dispose() {
    _closeProfilePip();
    if (PodcastPlayback.instance.profileId == widget.profileId) {
      unawaited(
        PodcastPlayback.instance.stop().catchError((Object error) {
          debugPrint('Could not stop podcasts when leaving profile: $error');
        }),
      );
    }
    MusicMiniPlayerService.instance.removeListener(_onMusicMiniStateChanged);
    ServiceFeatures.instance.removeListener(_onServiceFeaturesChanged);
    musicMiniSpinController.dispose();
    musicMiniSearch.dispose();
    if (identical(miniPlayerEntryNode, _miniPlayFocus)) miniPlayerEntryNode = null;
    _miniPlayFocus.dispose();
    clock?.cancel();
    serviceAccessPoll?.cancel();
    welcomeFadeTimer?.cancel();
    welcomeRemoveTimer?.cancel();
    sharedFamilyTimer?.cancel();
    for (final sub in sharedFamilySubscriptions) {
      unawaited(sub.cancel());
    }
    sharedFamilySubscriptions.clear();
    unawaited(sharedFamilyPlayer?.dispose());
    unawaited(shortcutSub?.cancel());
    unawaited(deepLinkSub?.cancel());
    RemoteInbox.instance.notices.removeListener(_onInboxUpdated);
    DeviceConnection.instance.status.removeListener(_onConnectionStatusChanged);
    DeviceConnection.instance.homeHub.removeListener(_onHomeHubChanged);
    SleepMode.instance.removeListener(_onSleepModeChanged);
    _billingController.dispose();
    unawaited(_billingCheckout.restore());
    if (HubCalls.instance.profileId == widget.profileId) unawaited(HubCalls.instance.setProfile(null));
    super.dispose();
  }

  Future<void> _onSleepModeChanged() async {
    if (!mounted || _sleepPromptVisible) {
      return;
    }
    final sleep = SleepMode.instance;
    if (sleep.countdownPromptId <= _handledSleepPromptId ||
        sleep.deadline == null) {
      return;
    }
    _handledSleepPromptId = sleep.countdownPromptId;
    _sleepPromptVisible = true;
    // When the timer finishes (and the screen/playback have been dealt with) the
    // "ending now" box closes by itself instead of sitting there.
    var sawFinishing = false;
    void closeWhenDone() {
      if (sleep.applying) {
        sawFinishing = true;
      }
      if (sawFinishing &&
          !sleep.applying &&
          sleep.deadline == null &&
          mounted &&
          Navigator.of(context).canPop()) {
        sawFinishing = false;
        Navigator.of(context).pop();
      }
    }

    sleep.addListener(closeWhenDone);
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Viewing timer ending soon'),
          content: ListenableBuilder(
            listenable: sleep,
            builder: (_, __) {
              final seconds = sleep.remaining.inSeconds.clamp(0, 30);
              final end = sleep.deadline;
              final endText = end == null
                  ? ''
                  : ' Ends at ${TimeOfDay.fromDateTime(end.toLocal()).format(ctx)}.';
              return Text(
                seconds > 0
                    ? 'Your session ends in $seconds second${seconds == 1 ? '' : 's'}.$endText'
                    : 'Your timer is ending now.$endText',
              );
            },
          ),
          actions: [
            TextButton(
              onPressed: () {
                try {
                  sleep.extend(5);
                  Navigator.of(ctx).pop();
                } catch (error) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(error.toString())));
                }
              },
              child: const Text('+5 min'),
            ),
            TextButton(
              onPressed: () {
                try {
                  sleep.extend(15);
                  Navigator.of(ctx).pop();
                } catch (error) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(error.toString())));
                }
              },
              child: const Text('+15 min'),
            ),
            TextButton(
              onPressed: () {
                try {
                  sleep.extend(30);
                  Navigator.of(ctx).pop();
                } catch (error) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(error.toString())));
                }
              },
              child: const Text('+30 min'),
            ),
            FilledButton(
              onPressed: () {
                sleep.cancelTimer();
                Navigator.of(ctx).pop();
              },
              child: const Text('Cancel timer'),
            ),
          ],
        ),
      );
    } finally {
      sleep.removeListener(closeWhenDone);
      _sleepPromptVisible = false;
    }
  }

  void _onMusicMiniStateChanged() {
    final mini = MusicMiniPlayerService.instance;
    if (mini.playing) {
      if (!musicMiniSpinController.isAnimating) {
        musicMiniSpinController.repeat();
      }
    } else {
      musicMiniSpinController.stop();
    }
    if (!mini.visible && showMusicMiniQueuePanel && mounted) {
      setState(() => showMusicMiniQueuePanel = false);
    } else if (mounted) {
      setState(() {});
    }
  }

  Future<void> _openMusicFromMiniPlayer() async {
    MusicMiniPlayerService.instance.hideMini();
    if (mounted) {
      setState(() => showMusicMiniQueuePanel = false);
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MusicScreen(profileId: widget.profileId),
      ),
    );
  }

  Map<String, String>? _sharedFamilyHeadersForUrl(String url) {
    final parsed = Uri.tryParse(url);
    final path = parsed?.path.toLowerCase() ?? '';
    if (path.contains('/api/immich/assets/')) {
      return null;
    }
    return {'x-api-key': sharedFamilyAlbumSettings.apiKey.trim()};
  }

  SharedFamilyAsset? get _activeSharedFamilyAsset =>
      sharedFamilyAssets.isEmpty ? null : sharedFamilyAssets[sharedFamilyIndex];

  Future<void> _ensureSharedFamilyPlayer() async {
    if (sharedFamilyPlayer != null) {
      return;
    }
    MediaKit.ensureInitialized();
    final created = Player();
    final controller = VideoController(
        created,
        configuration: videoControllerConfigurationFor(),
      );
    sharedFamilyPlayer = created;
    sharedFamilyVideoController = controller;
    sharedFamilySubscriptions.add(
      created.stream.completed.listen((done) {
        if (done) {
          unawaited(_advanceSharedFamily(next: true));
        }
      }),
    );
    sharedFamilySubscriptions.add(
      created.stream.error.listen((message) {
        if (!mounted) {
          return;
        }
        setState(
          () => sharedFamilyStatus =
              'Video could not play. Moving to the next item.',
        );
        unawaited(_advanceSharedFamily(next: true));
      }),
    );
  }

  void _scheduleSharedFamilyAdvance() {
    sharedFamilyTimer?.cancel();
    if (!sharedFamilyPlaying) {
      return;
    }
    final active = _activeSharedFamilyAsset;
    if (active == null || active.isVideo) {
      return;
    }
    sharedFamilyTimer = Timer(
      Duration(seconds: sharedFamilyAlbumSettings.seconds),
      () => unawaited(_advanceSharedFamily(next: true)),
    );
  }

  Future<void> _openSharedFamilyVideo(SharedFamilyAsset asset) async {
    await _ensureSharedFamilyPlayer();
    final player = sharedFamilyPlayer;
    if (player == null) {
      return;
    }
    await player.setVolume(sharedFamilyVideoMuted ? 0 : 100);
    await player.open(
      Media(
        asset.playbackUrl,
        httpHeaders: _sharedFamilyHeadersForUrl(asset.playbackUrl),
      ),
    );
    if (!sharedFamilyPlaying) {
      await player.pause();
    }
  }

  Future<void> _prepareSharedFamilyActive() async {
    final active = _activeSharedFamilyAsset;
    sharedFamilyTimer?.cancel();
    if (active == null) {
      return;
    }
    if (active.isVideo) {
      await _openSharedFamilyVideo(active);
      return;
    }
    if (sharedFamilyPlayer != null) {
      await sharedFamilyPlayer!.stop();
    }
    _scheduleSharedFamilyAdvance();
    final nextIndex = sharedFamilyAssets.length <= 1
        ? -1
        : (sharedFamilyIndex + 1) % sharedFamilyAssets.length;
    if (!mounted || nextIndex < 0) {
      return;
    }
    final next = sharedFamilyAssets[nextIndex];
    if (!next.isVideo) {
      unawaited(
        precacheImage(
          NetworkImage(
            next.thumbnailUrl,
            headers: _sharedFamilyHeadersForUrl(next.thumbnailUrl),
          ),
          context,
        ),
      );
    }
  }

  Future<void> _advanceSharedFamily({required bool next}) async {
    if (sharedFamilyAssets.length <= 1) {
      return;
    }
    final delta = next ? 1 : -1;
    setState(() {
      sharedFamilyIndex =
          (sharedFamilyIndex + delta + sharedFamilyAssets.length) %
          sharedFamilyAssets.length;
      sharedFamilyStatus = null;
    });
    await _prepareSharedFamilyActive();
  }

  Future<void> _toggleSharedFamilyPlayPause() async {
    final active = _activeSharedFamilyAsset;
    if (active == null) {
      return;
    }
    setState(() => sharedFamilyPlaying = !sharedFamilyPlaying);
    if (active.isVideo) {
      final player = sharedFamilyPlayer;
      if (player == null) {
        return;
      }
      if (sharedFamilyPlaying) {
        await player.play();
      } else {
        await player.pause();
      }
      return;
    }
    _scheduleSharedFamilyAdvance();
  }

  Future<void> _toggleSharedFamilySound() async {
    final player = sharedFamilyPlayer;
    if (player == null) {
      return;
    }
    setState(() => sharedFamilyVideoMuted = !sharedFamilyVideoMuted);
    await player.setVolume(sharedFamilyVideoMuted ? 0 : 100);
  }

  Future<void> _refreshSharedFamilyAssets() async {
    sharedFamilyTimer?.cancel();
    if (!sharedFamilyAlbumSettings.isConfigured) {
      if (sharedFamilyPlayer != null) {
        await sharedFamilyPlayer!.stop();
      }
      if (mounted) {
        setState(() {
          sharedFamilyAssets = const [];
          sharedFamilyIndex = 0;
          sharedFamilyStatus = null;
        });
      }
      return;
    }
    if (mounted) {
      setState(() => sharedFamilyStatus = 'Loading Family slideshow...');
    }
    try {
      final loaded = await const SharedFamilyAlbumService().assets(
        proxyUrl: sharedFamilyAlbumSettings.proxyUrl,
        host: sharedFamilyAlbumSettings.serverUrl,
        apiKey: sharedFamilyAlbumSettings.apiKey,
        albumIds: sharedFamilyAlbumSettings.albumIds,
      );
      if (!mounted) {
        return;
      }
      if (loaded.isEmpty) {
        setState(() {
          sharedFamilyAssets = const [];
          sharedFamilyIndex = 0;
          sharedFamilyStatus =
              'No photos/videos found in the selected Immich album.';
        });
        return;
      }
      final ordered = List<SharedFamilyAsset>.from(loaded);
      if (sharedFamilyAlbumSettings.shuffle) {
        ordered.shuffle();
      }
      setState(() {
        sharedFamilyAssets = ordered;
        sharedFamilyIndex = 0;
        sharedFamilyPlaying = true;
        sharedFamilyVideoMuted = true;
        sharedFamilyStatus = null;
      });
      await _prepareSharedFamilyActive();
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(
        () => sharedFamilyStatus =
            'Could not load Family slideshow. Check Immich host/key/album.',
      );
    }
  }

  Future<void> _openSharedFamilyFullscreen() async {
    final active = _activeSharedFamilyAsset;
    if (active == null) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            Positioned.fill(
              child: active.isVideo
                  ? (sharedFamilyVideoController == null
                        ? const Center(child: CircularProgressIndicator())
                        : Video(
                            controller: sharedFamilyVideoController!,
                            controls: NoVideoControls,
                          ))
                  : InteractiveViewer(
                      child: Center(
                        child: NetImage(
                          active.originalUrl,
                          headers: _sharedFamilyHeadersForUrl(
                            active.originalUrl,
                          ),
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
            ),
            Positioned(
              right: 16,
              top: 16,
              child: IconButton.filled(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _onInboxUpdated() {
    if (!mounted) {
      return;
    }
    _evaluateLoginActionOverlay();
  }

  bool get _hasUnreadInboxMessage =>
      RemoteInbox.instance.notices.value.any((message) => !message.opened);

  bool get _hasBillingPrompt {
    if (serviceLocked) {
      return true;
    }
    final reason = serviceLockReason.toLowerCase();
    return reason.contains('balance') ||
        reason.contains('billing') ||
        reason.contains('payment') ||
        reason.contains('due');
  }

  bool get _isPromptSnoozed =>
      loginPromptSnoozeUntilUtc != null &&
      loginPromptSnoozeUntilUtc!.isAfter(DateTime.now().toUtc());

  void _evaluateLoginActionOverlay() {
    if (!mounted || showWelcomeSplash) {
      return;
    }
    final shouldShow =
        !loginOverlayDismissed &&
        !_isPromptSnoozed &&
        (_hasUnreadInboxMessage || _hasBillingPrompt);
    if (shouldShow == showLoginActionOverlay) {
      return;
    }
    setState(() => showLoginActionOverlay = shouldShow);
  }

  void _handleShortcutAction(String action) {
    if (!mounted) {
      return;
    }
    switch (action) {
      case 'open_music':
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => MusicScreen(profileId: widget.profileId),
            ),
          ),
        );
        break;
      case 'open_live_tv':
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => LiveTvScreen(profileId: widget.profileId),
            ),
          ),
        );
        break;
      case 'resume_playback':
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => MusicScreen(profileId: widget.profileId),
            ),
          ),
        );
        break;
    }
  }

  void _handleDeepLinkAction(DeepLinkAction action) {
    if (!mounted) {
      return;
    }
    switch (action.route) {
      case 'music':
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => MusicScreen(
                profileId: widget.profileId,
                initialSection: action.query['section'],
                initialQuery: action.query['query'],
              ),
            ),
          ),
        );
        break;
      case 'livetv':
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => LiveTvScreen(
                profileId: widget.profileId,
                initialChannelId: action.query['channel'],
                initialChannelOptional: true,
              ),
            ),
          ),
        );
        break;
      case 'nfc':
        unawaited(_runNfcTag(action.query['id'] ?? ''));
        break;
      case 'home':
      default:
        setState(() => page = 0);
        break;
    }
  }

  void _onHomeHubChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _runNfcTag(String id) async {
    final run = await NfcAutomation.run(id);
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(run.message)));
    for (final open in run.openActions) {
      switch (open.route) {
        case 'music':
          unawaited(
            Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => MusicScreen(profileId: widget.profileId),
              ),
            ),
          );
        case 'livetv':
          unawaited(
            Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => LiveTvScreen(profileId: widget.profileId),
              ),
            ),
          );
        case 'rooms':
          unawaited(
            Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => const RoomsScreen()),
            ),
          );
        default:
          setState(() => page = 0);
      }
    }
  }

  void _onConnectionStatusChanged() {
    SoundHubClient.instance.start();
    unawaited(_refreshServiceAccess());
    unawaited(_refreshBillingNotices());
    unawaited(MediaCatalogWarmupService.instance.warmProfile(widget.profileId));
  }

  void _onServiceFeaturesChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshServiceAccess() async {
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty || !DeviceConnection.instance.isConnected) {
      if (mounted) {
        setState(() {
          serviceLocked = false;
          serviceLockReason = '';
        });
        _evaluateLoginActionOverlay();
      }
      ServiceFeatures.instance.reset();
      return;
    }
    try {
      final response = await liveTvControl.serviceAccess(
        expectedConnection: connection,
        profileId: widget.profileId,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        serviceLocked = response['locked'] == true;
        serviceLockReason = response['reason']?.toString().trim() ?? '';
      });
      unawaited(ServiceFeatures.instance.apply(response['features']));
      _evaluateLoginActionOverlay();
    } catch (_) {}
  }

  Future<void> _refreshBillingNotices() async {
    if (!mounted ||
        _billingNoticeDialogOpen ||
        DeviceConnection.instance.billingHidden) {
      return;
    }
    final candidate = await _billingNotices.refresh(
      profileId: widget.profileId,
      playbackActive: DeviceConnection.instance.mediaActive,
    );
    if (!mounted || candidate == null || _billingNoticeDialogOpen) {
      return;
    }
    await _showBillingNotice(candidate);
  }

  Future<void> _showBillingNotice(BillingNoticeCandidate candidate) async {
    if (!mounted) {
      return;
    }
    _billingNoticeDialogOpen = true;
    AppLog.breadcrumb('billing.notice.shown');
    BillingNoticeAction? action;
    try {
      action = await showDialog<BillingNoticeAction>(
        context: context,
        traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
        builder: (dialogContext) => BillingNoticeDialog(
          candidate: candidate,
          autofocusLater: AndroidTvPlatform.instance.isTv,
          onChoose: (chosen) {
            AppLog.breadcrumb('billing.notice.action.${chosen.name}');
            Navigator.of(dialogContext).pop(chosen);
          },
        ),
      );
    } finally {
      _billingNoticeDialogOpen = false;
      AppLog.breadcrumb('billing.notice.dismissed');
    }
    if (!mounted) {
      return;
    }
    switch (action) {
      case BillingNoticeAction.viewBill:
        _billingNotices.dismissForNow(candidate);
        setState(() => page = 3);
        break;
      case BillingNoticeAction.pay:
        _billingNotices.dismissForNow(candidate);
        await _payInvoiceFromNotice(candidate.invoice);
        break;
      case BillingNoticeAction.close:
        await _billingNotices.acknowledge(candidate);
        break;
      case BillingNoticeAction.later:
      case null:
        _billingNotices.dismissForNow(candidate);
        break;
    }
    unawaited(_refreshBillingNotices());
  }

  Future<void> _payInvoiceFromNotice(AccountInvoice invoice) async {
    if (_billingPaymentOpening) {
      return;
    }
    _billingPaymentOpening = true;
    AppLog.breadcrumb('billing.checkout.requested');
    try {
      final link = await _billingController.paymentLink(invoice);
      if (!mounted) {
        return;
      }
      if (link == null) {
        await notice(
          'Billing',
          _billingController.error.isNotEmpty
              ? _billingController.error
              : 'Could not open this invoice right now.',
        );
        return;
      }
      final opened = await _billingCheckout.open(link);
      AppLog.breadcrumb(
        opened
            ? 'billing.checkout.handoff_dispatched'
            : 'billing.checkout.no_handler',
      );
      if (!opened && mounted) {
        await notice(
          'Billing',
          'Could not open the payment page. Check that a compatible browser is installed.',
        );
      }
      await _billingController.load();
    } catch (error, stack) {
      AppLog.error(
        LogCategory.app,
        'Billing checkout handoff failed',
        error: StateError('Checkout failed (${error.runtimeType})'),
        stackTrace: stack,
      );
      if (mounted) {
        await notice(
          'Billing',
          'The payment page could not be opened. You can retry from Account.',
        );
      }
    } finally {
      try {
        await _billingCheckout.restore();
      } catch (error, stack) {
        AppLog.warn(
          LogCategory.app,
          'Checkout window restoration failed',
          error: StateError('Restore failed (${error.runtimeType})'),
          stackTrace: stack,
        );
      }
      _billingPaymentOpening = false;
    }
  }

  Future<void> _refreshHomeFromPullDown() async {
    final connection = DeviceConnection.instance;
    await connection.checkNow();
    if (!kIsWeb) {
      await AppUpdates.instance.check();
    }
    await _refreshServiceAccess();
    await _refreshBillingNotices();
    if (!mounted) {
      return;
    }
    setState(() {
      now = DateTime.now();
    });
  }

  String get time {
    final hour = now.hour % 12 == 0 ? 12 : now.hour % 12;
    final minute = now.minute.toString().padLeft(2, '0');
    return '$hour:$minute ${now.hour >= 12 ? "PM" : "AM"}';
  }

  String get date {
    const weekdays = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return '${weekdays[now.weekday - 1]}, ${months[now.month - 1]} ${now.day}';
  }

  String get greeting {
    if (now.hour < 12) return 'Good morning';
    if (now.hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  Future<void> notice(String title, String message) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 460,
          child: Text(message, style: const TextStyle(fontSize: 20)),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Widget card(Widget child) {
    return HoverLift(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(26),
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Colors.white.withAlpha(12)),
        ),
        child: child,
      ),
    );
  }

  Widget heading(String title, String subtitle) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(subtitle, style: TextStyle(fontSize: 19, color: muted)),
        ],
      ),
    );
  }

  Widget _welcomeOverlayContent(String profileName) {
    final salutation = profileName.isEmpty
        ? 'Welcome back'
        : 'Welcome back, $profileName';
    return AnimatedOpacity(
      opacity: welcomeVisible ? 1 : 0,
      duration: const Duration(milliseconds: 620),
      curve: Curves.easeOutCubic,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              MillitopThemeController.instance.current.surface.withAlpha(238),
              panel.withAlpha(222),
            ],
          ),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.waving_hand_rounded, size: 64, color: accent),
              const SizedBox(height: 14),
              Text(
                salutation,
                style: const TextStyle(
                  fontSize: 40,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                welcomeSayings[welcomeSayingIndex],
                style: TextStyle(fontSize: 22, color: muted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _welcomeOverlay(String profileName) {
    return AbsorbPointer(
      absorbing: true,
      child: _welcomeOverlayContent(profileName),
    );
  }

  Widget _sharedFamilyCard({required bool compact}) {
    final active = _activeSharedFamilyAsset;
    final statusText = sharedFamilyStatus;
    final controlsEnabled = active != null && sharedFamilyAssets.length > 1;
    return card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            sharedFamilyAlbumSettings.albumLabel.isEmpty
                ? 'Family Slideshow'
                : sharedFamilyAlbumSettings.albumLabel,
            style: TextStyle(
              fontSize: compact ? 18 : 21,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          AspectRatio(
            aspectRatio: 16 / 9,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: DecoratedBox(
                decoration: const BoxDecoration(color: Colors.black),
                child: active == null
                    ? Center(
                        child: Text(
                          statusText ??
                              'Set Immich host, API key, and album in Settings.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: muted),
                        ),
                      )
                    : Stack(
                        children: [
                          Positioned.fill(
                            child: active.isVideo
                                ? (sharedFamilyVideoController == null
                                      ? const Center(
                                          child: CircularProgressIndicator(),
                                        )
                                      : Video(
                                          controller:
                                              sharedFamilyVideoController!,
                                          controls: NoVideoControls,
                                        ))
                                : NetImage(
                                    active.thumbnailUrl,
                                    fit: BoxFit.cover,
                                    headers: _sharedFamilyHeadersForUrl(
                                      active.thumbnailUrl,
                                    ),
                                    errorBuilder: (_, __, ___) => Center(
                                      child: Text(
                                        'Image unavailable',
                                        style: TextStyle(color: muted),
                                      ),
                                    ),
                                  ),
                          ),
                          if (active.isVideo && sharedFamilyVideoMuted)
                            Positioned(
                              right: 10,
                              bottom: 10,
                              child: FilledButton.icon(
                                onPressed: _toggleSharedFamilySound,
                                icon: const Icon(Icons.volume_up),
                                label: const Text('Play with sound'),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            statusText ??
                (active == null
                    ? 'Not configured.'
                    : '${active.type} • ${active.filename}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: muted),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              IconButton(
                onPressed: controlsEnabled
                    ? () => unawaited(_advanceSharedFamily(next: false))
                    : null,
                icon: const Icon(Icons.skip_previous),
                tooltip: 'Previous',
              ),
              IconButton.filled(
                onPressed: active == null
                    ? null
                    : () => unawaited(_toggleSharedFamilyPlayPause()),
                icon: Icon(
                  sharedFamilyPlaying ? Icons.pause : Icons.play_arrow,
                ),
                tooltip: sharedFamilyPlaying ? 'Pause' : 'Play',
              ),
              IconButton(
                onPressed: controlsEnabled
                    ? () => unawaited(_advanceSharedFamily(next: true))
                    : null,
                icon: const Icon(Icons.skip_next),
                tooltip: 'Next',
              ),
              IconButton(
                onPressed: active == null
                    ? null
                    : () => unawaited(_refreshSharedFamilyAssets()),
                icon: const Icon(Icons.shuffle),
                tooltip: 'Shuffle now',
              ),
              IconButton(
                onPressed: active == null
                    ? null
                    : () => unawaited(_toggleSharedFamilySound()),
                icon: Icon(
                  sharedFamilyVideoMuted ? Icons.volume_off : Icons.volume_up,
                ),
                tooltip: 'Toggle sound',
              ),
              IconButton(
                onPressed: active == null
                    ? null
                    : () => unawaited(_openSharedFamilyFullscreen()),
                icon: const Icon(Icons.fullscreen),
                tooltip: 'Fullscreen',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _loadHiddenApps() async {
    try {
      final hidden = await HomePreferences().hiddenApps(widget.profileId);
      if (mounted) setState(() => _hiddenApps = hidden);
    } catch (_) {
      // Sidebar falls back to showing every app.
    }
  }

  bool _blockedByServiceLock() {
    if (!serviceLocked) return false;
    unawaited(
      notice(
        'Service locked',
        serviceLockReason.isEmpty
            ? 'This service is currently locked until billing is restored.'
            : serviceLockReason,
      ),
    );
    return true;
  }

  void _pushFromSidebar(Widget Function() builder) {
    if (_blockedByServiceLock()) return;
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => builder()),
      ),
    );
  }

  /// Navigation entries shared by the TV/desktop sidebar and the
  /// phone/tablet shell.
  ({List<SidebarEntry> primary, List<SidebarEntry> more, List<SidebarEntry> bottom})
      _launcherNav(List<RemoteNotice> notices) {
    SidebarEntry pageEntry(int index, IconData icon, {int badge = 0}) =>
        SidebarEntry(
          key: ValueKey('sidebar-page-$index'),
          label: pages[index],
          icon: icon,
          selected: page == index,
          badge: badge,
          onPressed: () => _selectPage(index),
        );
    return (
      primary: [
            pageEntry(0, Icons.home_rounded),
            SidebarEntry(
              key: const ValueKey('sidebar-search'),
              label: 'Search',
              icon: Icons.search_rounded,
              onPressed: () {
                if (!_blockedByServiceLock()) _openGlobalSearch();
              },
            ),
            if (!_hiddenApps.contains('native:iptvnator'))
              SidebarEntry(
                key: const ValueKey('sidebar-live-tv'),
                label: 'Live TV',
                icon: Icons.live_tv_rounded,
                onPressed: () => _pushFromSidebar(
                  () => LiveTvScreen(profileId: widget.profileId),
                ),
              ),
            if (!_hiddenApps.contains('native:vod'))
              SidebarEntry(
                key: const ValueKey('sidebar-movies'),
                label: 'Movies & Series',
                icon: Icons.movie_filter_rounded,
                onPressed: () => _pushFromSidebar(
                  () => LiveTvMediaScreen(profileId: widget.profileId),
                ),
              ),
            if (!_hiddenApps.contains('native:music') &&
                ServiceFeatures.instance.musicOn)
              SidebarEntry(
                key: const ValueKey('sidebar-music'),
                label: 'Music',
                icon: Icons.graphic_eq_rounded,
                onPressed: () => _pushFromSidebar(
                  () => MusicScreen(profileId: widget.profileId),
                ),
              ),
            pageEntry(5, Icons.queue_music_rounded),
          ],
      more: [
            pageEntry(1, Icons.explore_outlined),
            pageEntry(2, Icons.fiber_manual_record_outlined),
            pageEntry(
              4,
              Icons.campaign_outlined,
              badge: notices.where((m) => !m.opened).length,
            ),
            pageEntry(3, Icons.person_outline_rounded),
            // App Store now lives in Settings.
          ],
      bottom: [
            // Only for households that use Home Hub (turned on per household
            // on the dashboard).
            if (DeviceConnection.instance.homeHubEnabled)
              SidebarEntry(
                key: const ValueKey('sidebar-home-hub'),
                label: 'Go to Home Hub',
                icon: Icons.home_work_outlined,
                // Signed in automatically when this device is signed in with
                // an email; the browser version opens it in place.
                onPressed: () => unawaited(openHomeHub()),
              ),
            if (kIsWeb)
              SidebarEntry(
                key: const ValueKey('sidebar-get-app'),
                label: 'Download the app',
                icon: Icons.download_rounded,
                onPressed: () => unawaited(_openDownloadApp()),
              ),
            SidebarEntry(
              key: const ValueKey('sidebar-help'),
              label: 'Get help',
              icon: Icons.support_agent,
              onPressed: () => unawaited(support()),
            ),
            if (PipPlaybackController.instance.hasVisibleMiniPlayer)
              SidebarEntry(
                key: const ValueKey('tv-header-stop-pip'),
                label: 'Stop playback',
                icon: Icons.stop_circle_outlined,
                onPressed: () =>
                    unawaited(PipPlaybackController.instance.close()),
              ),
            SidebarEntry(
              key: const ValueKey('launcher-themes'),
              label: 'Themes',
              icon: Icons.palette_outlined,
              onPressed: () => unawaited(_openThemePicker()),
            ),
            SidebarEntry(
              key: const ValueKey('launcher-settings'),
              label: 'Settings',
              icon: Icons.settings_outlined,
              onPressed: _openSettings,
            ),
          ],
    );
  }

  Widget _sidebar() {
    final profileName =
        SelectedProfileScope.maybeOf(context)?.profile.name.trim() ?? '';
    return ValueListenableBuilder<List<RemoteNotice>>(
      valueListenable: RemoteInbox.instance.notices,
      builder: (context, notices, _) => AnimatedBuilder(
        animation: PipPlaybackController.instance,
        builder: (context, _) {
          final nav = _launcherNav(notices);
          return LauncherSidebar(
            profileName: profileName,
            primary: nav.primary,
            more: nav.more,
            bottom: nav.bottom,
          );
        },
      ),
    );
  }

  /// Phone/tablet/foldable frame (see MobileShell). Footer actions (sleep,
  /// this device, switch profile) and the rest of the menu live in More.
  Widget _mobileShell(LauncherLayout layout, Widget pageBody) {
    final profile = SelectedProfileScope.maybeOf(context);
    final profileName = profile?.profile.name.trim() ?? '';
    bool canLeave() =>
        !AppUpdates.instance.view.value.busy &&
        !AppUpdates.instance.recoveryRequired &&
        !StoreJob.operationActive;
    return ValueListenableBuilder<List<RemoteNotice>>(
      valueListenable: RemoteInbox.instance.notices,
      builder: (context, notices, _) => AnimatedBuilder(
        animation: Listenable.merge([
          PipPlaybackController.instance,
          DeviceConnection.instance.status,
        ]),
        builder: (context, _) {
          final nav = _launcherNav(notices);
          final all = [...nav.primary, ...nav.more, ...nav.bottom];
          List<SidebarEntry> pick(List<String> keys) => [
            for (final key in keys)
              ...all.where((entry) => entry.key == ValueKey(key)),
          ];
          SidebarEntry action(
            String key,
            String label,
            IconData icon,
            VoidCallback run,
          ) => SidebarEntry(
            key: ValueKey(key),
            label: label,
            icon: icon,
            onPressed: () {
              if (canLeave()) run();
            },
          );
          return MobileShell(
            layout: layout,
            profileName: profileName,
            connected: DeviceConnection.instance.isConnected,
            onAskMavae: _askMavae,
            onMessages: () => _selectPage(4),
            unreadMessages: notices.where((m) => !m.opened).length,
            destinations: pick([
              'sidebar-page-0',
              'sidebar-live-tv',
              'sidebar-movies',
              'sidebar-music',
            ]),
            menu: [
              MobileMenuSection(
                'Watch & listen',
                pick([
                  'sidebar-search',
                  'sidebar-page-5',
                  'sidebar-page-1',
                  'sidebar-page-2',
                ]),
              ),
              MobileMenuSection(
                'Your account',
                pick(['sidebar-page-3']),
              ),
              MobileMenuSection('This device', [
                action(
                  'mobile-sleep',
                  'Sleep sounds & timer',
                  Icons.nightlight_round,
                  _openSleepModeModal,
                ),
                ...pick(['tv-header-stop-pip']),
                action(
                  'mobile-device',
                  'This device',
                  Icons.devices_other_outlined,
                  () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => const DeviceSetupScreen(),
                    ),
                  ),
                ),
                if (profile != null)
                  action(
                    'mobile-switch-profile',
                    'Switch profile',
                    Icons.switch_account_outlined,
                    profile.switchProfile,
                  ),
                ...pick(['launcher-themes', 'launcher-settings']),
              ]),
              MobileMenuSection(
                'Help',
                pick(['sidebar-get-app', 'sidebar-help', 'sidebar-home-hub']),
              ),
            ],
            body: pageBody,
          );
        },
      ),
    );
  }

  bool _touchLayout(BuildContext context) =>
      !AndroidTvPlatform.instance.isTv &&
      launcherLayoutFor(MediaQuery.sizeOf(context)) != LauncherLayout.wide;

  Widget _withSidebar(bool compact, Widget content) {
    if (compact) return content;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sidebar(),
        const SizedBox(width: 32),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 24),
            child: content,
          ),
        ),
      ],
    );
  }

  void _openGlobalSearch() {
    final mavae = MavaeScope.maybeOf(context);
    if (mavae == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Search is starting up. Try again in a moment.')),
      );
      return;
    }
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => GlobalSearchScreen(
            profileId: widget.profileId,
            sources: GlobalSearchSources.fromAgent(mavae.agent),
            onOpen: mavae.openMatch,
            onAskMavae: mavae.show,
          ),
        ),
      ),
    );
  }

  void _askMavae() {
    final mavae = MavaeScope.maybeOf(context);
    if (mavae == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Mavae is starting up. Try again in a moment.')),
      );
      return;
    }
    unawaited(mavae.show());
  }

  Widget home() {
    final compact = MediaQuery.sizeOf(context).width < 1000;
    final preset = context.millitopTheme.layoutPreset;
    final profileName =
        SelectedProfileScope.maybeOf(context)?.profile.name.trim() ?? '';
    final greetingWithName = profileName.isEmpty
        ? greeting
        : '$greeting, $profileName';
    Widget welcomeMessage() => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: SizedBox(
        height: compact ? 38 : 42,
        child: RotatingWelcomeMessage(
          initialIndex: welcomeSayingIndex,
          style: TextStyle(fontSize: compact ? 15 : 18, color: muted),
        ),
      ),
    );
    final hero = compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                greetingWithName,
                style: TextStyle(fontSize: 22, color: muted),
              ),
              welcomeMessage(),
              const SizedBox(height: 6),
              Text(
                time,
                style: const TextStyle(
                  fontSize: 42,
                  fontWeight: FontWeight.w300,
                ),
              ),
              Text(date, style: TextStyle(fontSize: 16, color: muted)),
              const SizedBox(height: 16),
              card(LiveWeatherCard(profileId: widget.profileId)),
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: switch (preset) {
              MillitopLayoutPreset.haloSplit => [
                Expanded(
                  child: card(LiveWeatherCard(profileId: widget.profileId)),
                ),
                const SizedBox(width: 28),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        greetingWithName,
                        style: TextStyle(fontSize: 28, color: muted),
                      ),
                      welcomeMessage(),
                      const SizedBox(height: 6),
                      Text(
                        time,
                        style: const TextStyle(
                          fontSize: 64,
                          fontWeight: FontWeight.w300,
                        ),
                      ),
                      Text(date, style: TextStyle(fontSize: 21, color: muted)),
                    ],
                  ),
                ),
              ],
              _ => [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        greetingWithName,
                        style: TextStyle(fontSize: 28, color: muted),
                      ),
                      welcomeMessage(),
                      const SizedBox(height: 6),
                      Text(
                        time,
                        style: const TextStyle(
                          fontSize: 64,
                          fontWeight: FontWeight.w300,
                        ),
                      ),
                      Text(date, style: TextStyle(fontSize: 21, color: muted)),
                    ],
                  ),
                ),
                const SizedBox(width: 28),
                Expanded(
                  child: card(LiveWeatherCard(profileId: widget.profileId)),
                ),
              ],
            },
          );

    final infoBlocks = compact
        ? <Widget>[
            // Family Album temporarily disabled.
            if (_sharedFamilyAlbumEnabled) _sharedFamilyCard(compact: true),
            card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'From your support team',
                    style: TextStyle(fontSize: 18),
                  ),
                  const SizedBox(height: 10),
                  ValueListenableBuilder<List<RemoteNotice>>(
                    valueListenable: RemoteInbox.instance.notices,
                    builder: (context, messages, _) => Text(
                      messages.isEmpty
                          ? 'No admin messages received yet.'
                          : '${messages.where((m) => !m.opened).length} unread - ${messages.first.title}',
                      style: TextStyle(
                        fontSize: 15,
                        color: muted,
                        height: 1.35,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TvButton(
                    label: 'View messages',
                    icon: Icons.campaign_outlined,
                    onPressed: () => setState(() => page = 4),
                  ),
                ],
              ),
            ),
          ]
        : <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Family Album temporarily disabled.
                if (_sharedFamilyAlbumEnabled) ...[
                  Expanded(flex: 4, child: _sharedFamilyCard(compact: false)),
                  const SizedBox(width: 18),
                ],
                Expanded(
                  flex: _sharedFamilyAlbumEnabled ? 3 : 1,
                  child: card(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'From your support team',
                          style: TextStyle(fontSize: 21),
                        ),
                        const SizedBox(height: 10),
                        ValueListenableBuilder<List<RemoteNotice>>(
                          valueListenable: RemoteInbox.instance.notices,
                          builder: (context, messages, _) => Text(
                            messages.isEmpty
                                ? 'No admin messages received yet.'
                                : '${messages.where((m) => !m.opened).length} unread - ${messages.first.title}',
                            style: TextStyle(
                              fontSize: 18,
                              color: muted,
                              height: 1.4,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(height: 16),
                        TvButton(
                          label: 'View messages',
                          icon: Icons.campaign_outlined,
                          onPressed: () => setState(() => page = 4),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ];

    // Only the TV Home's "More from MILLITOP" panel shows this now; phones,
    // tablets and PCs have Get help in their menus and the App Store is in
    // Settings.
    final actionButtons = <Widget>[
      TvButton(
        label: 'Support Assist',
        icon: Icons.support_agent,
        onPressed: support,
      ),
    ];

    final searchHero = Padding(
      padding: EdgeInsets.only(bottom: compact ? 22 : 34),
      child: HomeSearchHero(
        compact: compact,
        autofocus: !serviceLocked,
        onSearch: _openGlobalSearch,
        onAskMavae: _askMavae,
      ),
    );

    // Game Day: scoreboards for the teams this person follows in Home Hub.
    final sportsStrip = SportsScoreboardStrip(
      key: ValueKey('home-sports-${widget.profileId}'),
      profileId: widget.profileId,
      compact: compact,
      onWatch: _watchSportsGame,
      onOpenSchedule: () => unawaited(_openSportsSchedule()),
    );

    if (AndroidTvPlatform.instance.isTv) {
      return ExcludeFocus(
        excluding: serviceLocked,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            searchHero,
            sportsStrip,
            HomeAppTiles(profileId: widget.profileId),
            const SizedBox(height: 12),
            ExpansionTile(
              key: PageStorageKey('tv-home-more-${widget.profileId}'),
              title: const Text('More from MILLITOP'),
              subtitle: const Text('Weather, messages and other Home actions'),
              childrenPadding: const EdgeInsets.all(12),
              children: [
                hero,
                const SizedBox(height: 16),
                ...infoBlocks,
                const SizedBox(height: 16),
                ...actionButtons,
              ],
            ),
          ],
        ),
      );
    }
    final mavae = MavaeScope.maybeOf(context);
    // Same order for every theme, matching the approved Home design:
    // welcome, search, Continue watching, Your apps.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HomeWelcomeBar(
          profileId: widget.profileId,
          profileName: profileName,
          greeting: greetingWithName,
          time: time,
          date: date,
          compact: compact,
          welcomeSayingIndex: welcomeSayingIndex,
        ),
        SizedBox(height: compact ? 20 : 30),
        searchHero,
        sportsStrip,
        HomeAppTiles(
          profileId: widget.profileId,
          afterContinue: mavae == null
              ? null
              : HomePicksRow(
                  key: ValueKey('home-picks-${widget.profileId}'),
                  compact: compact,
                  load: mavae.agent.recommendations,
                  onOpen: mavae.openMatch,
                  preview: (pick) => PreviewPlayback.forMedia(
                    widget.profileId,
                    sourceId: pick.sourceId,
                    mediaId: pick.mediaId,
                    mediaType: pick.mediaType,
                  ),
                ),
        ),
        // Wide screens have these in the sidebar and phones/tablets in More;
        // only the remaining compact layouts (none today) show them here.
        if (compact && !_touchLayout(context)) ...[
          const SizedBox(height: 26),
          ...infoBlocks,
          const SizedBox(height: 24),
          ...actionButtons,
        ],
      ],
    );
  }

  void _watchSportsGame(SportsGame game) {
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => LiveTvScreen(profileId: widget.profileId, sportsGame: game),
        ),
      ),
    );
  }

  Future<void> _openSportsSchedule() async {
    final game = await Navigator.of(context).push<SportsGame>(
      MaterialPageRoute<SportsGame>(builder: (_) => SportsScheduleScreen(profileId: widget.profileId)),
    );
    if (game != null && mounted) _watchSportsGame(game);
  }

  Widget _buildMusicMiniPlayerOverlay() {
    final mini = MusicMiniPlayerService.instance;
    final active = mini.activeTrack;
    if (!mini.visible || active == null) {
      return const SizedBox.shrink();
    }
    final cover = mini.coverArtUrl(active);
    final searchText = musicMiniSearch.text.trim();
    final results = mini.searchSongs(searchText);
    final phone =
        !AndroidTvPlatform.instance.isTv &&
        launcherLayoutFor(MediaQuery.sizeOf(context)) == LauncherLayout.phone;
    if (phone) {
      // Docked above the bottom tabs on phones, as in the redesign.
      return Positioned(
        left: 8,
        right: 8,
        bottom: 72 + MediaQuery.paddingOf(context).bottom,
        child: Material(
          key: const ValueKey('music-mini-docked'),
          color: context.millitopTheme.panelColor,
          elevation: 8,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => unawaited(_openMusicFromMiniPlayer()),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
              child: Row(
                children: [
                  RotationTransition(
                    turns: musicMiniSpinController,
                    child: ClipOval(
                      child: Container(
                        width: 44,
                        height: 44,
                        color: const Color(0xFF141414),
                        child: cover == null
                            ? const Icon(Icons.album, color: Colors.white70)
                            : NetImage(
                                cover,
                                key: ValueKey(cover),
                                fit: BoxFit.cover,
                                gaplessPlayback: false,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.album,
                                  color: Colors.white70,
                                ),
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          active.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          active.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: mini.playing ? 'Pause' : 'Play',
                    onPressed: () => unawaited(
                      MusicMiniPlayerService.instance.togglePlayPause(),
                    ),
                    icon: Icon(mini.playing ? Icons.pause : Icons.play_arrow),
                  ),
                  IconButton(
                    tooltip: 'Next track',
                    onPressed: () =>
                        unawaited(MusicMiniPlayerService.instance.playNext()),
                    icon: const Icon(Icons.skip_next),
                  ),
                  CastButton(requestBuilder: MusicMiniPlayerService.instance.castRequest),
                  IconButton(
                    tooltip: 'Close mini player',
                    onPressed: () =>
                        unawaited(MusicMiniPlayerService.instance.closeMini()),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Positioned(
      right: 18,
      bottom: 110,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (showMusicMiniQueuePanel)
            Container(
              width: 360,
              height: 420,
              margin: const EdgeInsets.only(right: 12),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: musicMiniSearch,
                        decoration: const InputDecoration(
                          labelText: 'Add song to queue',
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: ListView(
                          children: [
                            const Text(
                              'Now playing queue',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 6),
                            const Divider(),
                            for (int i = 0; i < mini.queue.length; i++)
                              ListTile(
                                dense: true,
                                selected: i == mini.queueIndex,
                                title: Text(
                                  mini.queue[i].title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  mini.queue[i].artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onTap: () => unawaited(
                                  MusicMiniPlayerService.instance.playAt(i),
                                ),
                              ),
                            const SizedBox(height: 10),
                            const Text(
                              'Search to add',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            if (searchText.isEmpty)
                              const Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: Text(
                                  'Type in search to add more songs to this queue.',
                                  style: TextStyle(color: Colors.white70),
                                ),
                              ),
                            for (final track in results)
                              ListTile(
                                dense: true,
                                title: Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  '${track.artist} • ${track.album}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: IconButton(
                                  icon: const Icon(
                                    Icons.queue_play_next_outlined,
                                  ),
                                  onPressed: () {
                                    MusicMiniPlayerService.instance.addToQueue(
                                      track,
                                    );
                                    setState(() {});
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          SizedBox(
            width: 320,
            child: Card(
              elevation: 10,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        RotationTransition(
                          turns: musicMiniSpinController,
                          child: ClipOval(
                            child: Container(
                              width: 62,
                              height: 62,
                              color: const Color(0xFF141414),
                              child: cover == null
                                  ? const Icon(
                                      Icons.album,
                                      color: Colors.white70,
                                    )
                                  : NetImage(
                                      cover,
                                      key: ValueKey(cover),
                                      fit: BoxFit.cover,
                                      gaplessPlayback: false,
                                      errorBuilder: (_, __, ___) => const Icon(
                                        Icons.album,
                                        color: Colors.white70,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                active.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                active.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close mini player',
                          onPressed: () => unawaited(
                            MusicMiniPlayerService.instance.closeMini(),
                          ),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        IconButton(
                          onPressed: () => unawaited(
                            MusicMiniPlayerService.instance.playPrevious(),
                          ),
                          icon: const Icon(Icons.skip_previous),
                        ),
                        IconButton.filled(
                          focusNode: _miniPlayFocus,
                          onPressed: () => unawaited(
                            MusicMiniPlayerService.instance.togglePlayPause(),
                          ),
                          icon: Icon(
                            mini.playing ? Icons.pause : Icons.play_arrow,
                          ),
                        ),
                        IconButton(
                          onPressed: () => unawaited(
                            MusicMiniPlayerService.instance.playNext(),
                          ),
                          icon: const Icon(Icons.skip_next),
                        ),
                        const Spacer(),
                        CastButton(requestBuilder: MusicMiniPlayerService.instance.castRequest),
                        OutlinedButton.icon(
                          onPressed: () => setState(
                            () => showMusicMiniQueuePanel =
                                !showMusicMiniQueuePanel,
                          ),
                          icon: const Icon(Icons.queue_music),
                          label: const Text('Queue'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: () => unawaited(_openMusicFromMiniPlayer()),
                        child: const Text('Go to Music'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openSleepModeModal() async {
    await showSleepModeSheet(context, profileId: widget.profileId);
  }

  Future<void> _toggleSleepSoundsPlayback() async {
    final sounds = SleepSoundsController.instance;
    try {
      if (sounds.state == SleepSoundsState.paused) {
        await sounds.resume();
      } else {
        await sounds.pause();
      }
    } catch (e) {
      if (mounted) {
        await notice(
          'Sleep Sounds',
          e.toString().replaceFirst('Bad state: ', ''),
        );
      }
    }
  }

  Future<void> _stopSleepSoundsFromOverlay() async {
    try {
      await SleepSoundsController.instance.stop();
    } catch (e) {
      if (mounted) {
        await notice(
          'Sleep Sounds',
          e.toString().replaceFirst('Bad state: ', ''),
        );
      }
    }
  }

  Widget _buildSleepSoundsOverlay() {
    return AnimatedBuilder(
      animation: SleepSoundsController.instance,
      builder: (context, _) {
        final sounds = SleepSoundsController.instance;
        if (!sounds.running) {
          return const SizedBox.shrink();
        }
        return Positioned(
          left: 16,
          right: 16,
          bottom: 76,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Icon(Icons.nightlight_round),
                  Text('Sleep Sounds: ${sounds.state.name}'),
                  if (sounds.activeLayers.isNotEmpty)
                    Text(
                      sounds.activeLayers.join(', '),
                      style: const TextStyle(color: Colors.white70),
                    ),
                  OutlinedButton.icon(
                    onPressed: sounds.capabilities.supportsPauseResume
                        ? () => unawaited(_toggleSleepSoundsPlayback())
                        : null,
                    icon: Icon(
                      sounds.state == SleepSoundsState.paused
                          ? Icons.play_arrow
                          : Icons.pause,
                    ),
                    label: Text(
                      sounds.state == SleepSoundsState.paused
                          ? 'Resume'
                          : 'Pause',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => unawaited(_stopSleepSoundsFromOverlay()),
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop'),
                  ),
                  TextButton(
                    onPressed: _openSleepModeModal,
                    child: const Text('Open timer controls'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDarkScreenOverlay() {
    return ListenableBuilder(
      listenable: SleepMode.instance,
      builder: (context, _) {
        if (!SleepMode.instance.darkScreenModeEnabled) {
          return const SizedBox.shrink();
        }
        return Positioned.fill(
          child: ColoredBox(
            color: Colors.black,
            child: SafeArea(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: FilledButton.tonalIcon(
                    onPressed: () =>
                        SleepMode.instance.setDarkScreenMode(false),
                    icon: const Icon(Icons.visibility_outlined),
                    label: const Text('Exit dark-screen mode'),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> support() async {
    try {
      await SleepMode.instance.openSupport(widget.profileId);
    } catch (e) {
      if (mounted) {
        await notice(
          'Support Assist',
          e.toString().replaceFirst('Bad state: ', ''),
        );
      }
    }
  }

  Widget dvr() =>
      MediaLibraryHome(profileId: widget.profileId, recordings: true);

  Widget updates() => MessageInbox(profileId: widget.profileId);

  Widget account() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      CustomerAccountPanel(
        profileId: widget.profileId,
        controller: _billingController,
        enableBillNoticeModal: false,
      ),
      const HouseholdLoginsCard(),
    ],
  );

  void _openSettings() {
    Navigator.of(context)
        .push<void>(
          MaterialPageRoute<void>(
            builder: (_) => AppSettingsScreen(profileId: widget.profileId),
          ),
        )
        .then((_) => _loadHomePreferences());
  }

  Future<void> _openThemePicker() async {
    var draft = MillitopThemeController.instance.current.id;
    final selected = await showDialog<MillitopThemeId>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Choose interface theme'),
        content: SizedBox(
          width: 520,
          child: StatefulBuilder(
            builder: (context, setLocal) => SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final spec in MillitopThemeController.themes)
                    RadioListTile<MillitopThemeId>(
                      value: spec.id,
                      groupValue: draft,
                      onChanged: (value) {
                        if (value == null) {
                          return;
                        }
                        setLocal(() => draft = value);
                      },
                      title: Text(spec.label),
                      subtitle: Text(spec.summary),
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, draft),
            child: const Text('Apply theme'),
          ),
        ],
      ),
    );
    if (!mounted || selected == null) {
      return;
    }
    try {
      await HomePreferences().setVisualTheme(
        widget.profileId,
        MillitopThemeController.toStorage(selected),
      );
      MillitopThemeController.instance.setTheme(selected);
      ProfileSync.schedulePush(widget.profileId);
      setState(() {});
    } catch (_) {}
  }

  Future<void> _dismissLoginActionOverlay() async {
    if (!mounted) {
      return;
    }
    setState(() => showLoginActionOverlay = false);
    loginOverlayDismissed = true;
  }

  Future<void> _snoozeLoginActionOverlay(Duration duration) async {
    final until = DateTime.now().toUtc().add(duration);
    try {
      await HomePreferences().setLauncherPromptSnoozeUntil(
        widget.profileId,
        until,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        loginPromptSnoozeUntilUtc = until;
        showLoginActionOverlay = false;
        loginOverlayDismissed = true;
      });
    } catch (_) {}
  }

  Widget _loginActionOverlay() {
    final unread = RemoteInbox.instance.notices.value.where((m) => !m.opened);
    final latestMessage = unread.isNotEmpty ? unread.first : null;
    final hasBillingPrompt = _hasBillingPrompt;
    return DecoratedBox(
      decoration: BoxDecoration(color: Colors.black.withAlpha(178)),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.notifications_active_rounded, color: accent),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Before you continue',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (latestMessage != null) ...[
                    Text(
                      'Admin message: ${latestMessage.title}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      latestMessage.body,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (hasBillingPrompt) ...[
                    const Text(
                      'Billing action needed',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      serviceLockReason.isEmpty
                          ? 'Your account needs attention before all services are available.'
                          : serviceLockReason,
                    ),
                    const SizedBox(height: 16),
                  ],
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      if (hasBillingPrompt)
                        FilledButton.icon(
                          onPressed: () {
                            setState(() {
                              page = 3;
                              showLoginActionOverlay = false;
                              loginOverlayDismissed = true;
                            });
                          },
                          icon: const Icon(Icons.payments_outlined),
                          label: const Text('Pay now'),
                        ),
                      if (latestMessage != null)
                        FilledButton.tonalIcon(
                          onPressed: () {
                            setState(() {
                              page = 4;
                              showLoginActionOverlay = false;
                              loginOverlayDismissed = true;
                            });
                          },
                          icon: const Icon(Icons.mark_chat_read_outlined),
                          label: const Text('View message'),
                        ),
                      OutlinedButton(
                        onPressed: () =>
                            unawaited(_dismissLoginActionOverlay()),
                        child: const Text('Pay/View later'),
                      ),
                      PopupMenuButton<Duration>(
                        onSelected: (value) =>
                            unawaited(_snoozeLoginActionOverlay(value)),
                        itemBuilder: (context) => const [
                          PopupMenuItem(
                            value: Duration(minutes: 30),
                            child: Text('Remind me in 30 minutes'),
                          ),
                          PopupMenuItem(
                            value: Duration(hours: 2),
                            child: Text('Remind me in 2 hours'),
                          ),
                          PopupMenuItem(
                            value: Duration(hours: 24),
                            child: Text('Remind me tomorrow'),
                          ),
                        ],
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Text('Remind me in...'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _selectPage(int index) {
    if (serviceLocked && index != 3) {
      unawaited(
        notice(
          'Service locked',
          serviceLockReason.isEmpty
              ? 'This service is currently locked until billing is restored.'
              : serviceLockReason,
        ),
      );
      return;
    }
    setState(() => page = index);
  }

  Widget _navigationHeader(bool compact, MillitopLayoutPreset preset) {
    if (AndroidTvPlatform.instance.isTv) {
      return SizedBox(
        height: 58,
        child: Row(
          children: [
            const SizedBox(
              width: 118,
              child: Text(
                'MILLITOP TV',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            for (var i = 0; i < pages.length; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: TvButton(
                    label: pages[_navigationPageAt(i)],
                    height: 54,
                    selected: page == _navigationPageAt(i),
                    onPressed: () => _selectPage(_navigationPageAt(i)),
                  ),
                ),
              ),
            IconButton(
              key: const ValueKey('launcher-settings'),
              onPressed: _openSettings,
              tooltip: 'Settings',
              icon: const Icon(Icons.settings),
            ),
            IconButton(
              key: const ValueKey('launcher-themes'),
              onPressed: () => unawaited(_openThemePicker()),
              tooltip: 'Themes',
              icon: const Icon(Icons.palette_outlined),
            ),
            AnimatedBuilder(
              animation: PipPlaybackController.instance,
              builder: (_, _) => IconButton(
                key: const ValueKey('tv-header-stop-pip'),
                tooltip: 'Stop playback and close PiP',
                icon: const Icon(Icons.stop_circle_outlined),
                onPressed: PipPlaybackController.instance.hasVisibleMiniPlayer
                    ? () => unawaited(PipPlaybackController.instance.close())
                    : null,
              ),
            ),
          ],
        ),
      );
    }
    if (compact) {
      return Column(
        children: [
          Row(
            children: [
              IconButton(
                key: const ValueKey('launcher-settings'),
                onPressed: _openSettings,
                icon: const Icon(Icons.settings),
                tooltip: 'Settings',
              ),
              IconButton(
                key: const ValueKey('launcher-themes'),
                onPressed: () => unawaited(_openThemePicker()),
                icon: const Icon(Icons.palette_outlined),
                tooltip: 'Themes',
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'MILLITOP TV',
                  style: TextStyle(
                    fontSize: 18,
                    letterSpacing: 1.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 48,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: pages.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, i) => SizedBox(
                width: 118,
                child: TvButton(
                  label: pages[_navigationPageAt(i)],
                  selected: page == _navigationPageAt(i),
                  onPressed: () => _selectPage(_navigationPageAt(i)),
                ),
              ),
            ),
          ),
        ],
      );
    }

    final navButtons = <Widget>[
      for (int i = 0; i < pages.length; i++)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: TvButton(
              label: pages[_navigationPageAt(i)],
              height: 58,
              selected: page == _navigationPageAt(i),
              onPressed: () => _selectPage(_navigationPageAt(i)),
            ),
          ),
        ),
    ];

    switch (preset) {
      case MillitopLayoutPreset.commandDeck:
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 220,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Text(
                        'MILLITOP TV',
                        style: TextStyle(
                          fontSize: 21,
                          letterSpacing: 2,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        key: const ValueKey('launcher-settings'),
                        onPressed: _openSettings,
                        icon: const Icon(Icons.settings),
                        tooltip: 'Settings',
                      ),
                      IconButton(
                        key: const ValueKey('launcher-themes'),
                        onPressed: () => unawaited(_openThemePicker()),
                        icon: const Icon(Icons.palette_outlined),
                        tooltip: 'Themes',
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (int i = 0; i < pages.length; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: TvButton(
                        label: pages[_navigationPageAt(i)],
                        selected: page == _navigationPageAt(i),
                        height: 56,
                        onPressed: () => _selectPage(_navigationPageAt(i)),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Container(
                height: 68,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(
                    context.millitopTheme.cardRadius,
                  ),
                  color: panel.withAlpha(190),
                  border: Border.all(color: context.millitopTheme.softBorder),
                ),
                alignment: Alignment.centerLeft,
                child: Text(
                  'Now viewing: ${pages[page]}',
                  style: TextStyle(
                    fontSize: 20,
                    color: context.millitopTheme.mutedColor,
                  ),
                ),
              ),
            ),
          ],
        );
      case MillitopLayoutPreset.haloSplit:
        return Column(
          children: [
            Row(
              children: [
                IconButton(
                  key: const ValueKey('launcher-settings'),
                  onPressed: _openSettings,
                  icon: const Icon(Icons.settings),
                  tooltip: 'Settings',
                ),
                IconButton(
                  key: const ValueKey('launcher-themes'),
                  onPressed: () => unawaited(_openThemePicker()),
                  icon: const Icon(Icons.palette_outlined),
                  tooltip: 'Themes',
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'MILLITOP TV',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 22,
                      letterSpacing: 2.2,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
            const SizedBox(height: 8),
            Row(children: navButtons),
          ],
        );
      case MillitopLayoutPreset.emberStack:
        return Column(
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'MILLITOP TV',
                    style: TextStyle(
                      fontSize: 23,
                      letterSpacing: 1.4,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('launcher-settings'),
                  onPressed: _openSettings,
                  icon: const Icon(Icons.tune),
                  label: const Text('Settings'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  key: const ValueKey('launcher-themes'),
                  onPressed: () => unawaited(_openThemePicker()),
                  icon: const Icon(Icons.palette_outlined),
                  label: const Text('Themes'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (int i = 0; i < pages.length; i++)
                  SizedBox(
                    width: 180,
                    child: TvButton(
                      label: pages[_navigationPageAt(i)],
                      selected: page == _navigationPageAt(i),
                      height: 54,
                      onPressed: () => _selectPage(_navigationPageAt(i)),
                    ),
                  ),
              ],
            ),
          ],
        );
      case MillitopLayoutPreset.streamRail:
      case MillitopLayoutPreset.cinematicTopBar:
        return Row(
          children: [
            IconButton(
              key: const ValueKey('launcher-settings'),
              onPressed: _openSettings,
              icon: const Icon(Icons.settings),
              tooltip: 'Settings',
            ),
            IconButton(
              key: const ValueKey('launcher-themes'),
              onPressed: () => unawaited(_openThemePicker()),
              icon: const Icon(Icons.palette_outlined),
              tooltip: 'Themes',
            ),
            const SizedBox(width: 8),
            const Text(
              'MILLITOP TV',
              style: TextStyle(
                fontSize: 21,
                letterSpacing: 2,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 30),
            Expanded(child: Row(children: navButtons)),
          ],
        );
    }
  }

  Widget _pagedScrollBody({required bool alwaysScrollable}) {
    return SingleChildScrollView(
      key: ValueKey(page),
      physics: alwaysScrollable ? const AlwaysScrollableScrollPhysics() : null,
      padding: const EdgeInsets.only(bottom: 20),
      child: Stack(
        children: [
          IgnorePointer(
            ignoring: serviceLocked && page != 3,
            child: switch (page) {
              1 || 5 => const SizedBox(height: 400),
              2 => dvr(),
              3 => account(),
              4 => updates(),
              _ => home(),
            },
          ),
          if (serviceLocked && page != 3)
            Positioned.fill(
              child: DecoratedBox(
                decoration: const BoxDecoration(color: Color(0xAA000000)),
                child: Center(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.lock_outline, size: 40),
                          const SizedBox(height: 10),
                          const Text(
                            'Service locked',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            DeviceConnection.instance.billingHidden
                                ? 'Service is paused. Ask your account owner to check the bill.'
                                : serviceLockReason.isEmpty
                                ? 'Open Account to restore access.'
                                : serviceLockReason,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 10),
                          FilledButton(
                            onPressed: () => setState(() => page = 3),
                            child: const Text('Open Account'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 1000;
    final themePreset = context.millitopTheme.layoutPreset;
    final activeProfileName =
        SelectedProfileScope.maybeOf(context)?.profile.name.trim() ?? '';
    // Phones, tablets and foldables get a touch layout (bottom tabs or a
    // rail); TV and wide screens keep the sidebar/remote layout.
    final mobileLayout = AndroidTvPlatform.instance.isTv
        ? null
        : launcherLayoutFor(MediaQuery.sizeOf(context));
    final touchShell =
        mobileLayout != null && mobileLayout != LauncherLayout.wide;
    final Widget pageBody = FocusTraversalGroup(
                          policy: ReadingOrderTraversalPolicy(),
                          child: (page == 1 || page == 5) && !serviceLocked
                              ? PlaylistsScreen(
                                  key: ValueKey('${widget.profileId}:$page'),
                                  profileId: widget.profileId,
                                  embedded: true,
                                  view: page == 5
                                      ? PlaylistHubView.playlists
                                      : PlaylistHubView.discover,
                                )
                              : page == 0
                              ? RefreshIndicator(
                                  onRefresh: _refreshHomeFromPullDown,
                                  child: _pagedScrollBody(
                                    alwaysScrollable: true,
                                  ),
                                )
                              : _pagedScrollBody(alwaysScrollable: false),
                        );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (page != 0) setState(() => page = 0);
        },
        // Remote keys that jump straight into the floating mini player.
        if (AndroidTvPlatform.instance.isTv) ...{
          const SingleActivator(LogicalKeyboardKey.contextMenu):
              () => focusMiniPlayer(),
          const SingleActivator(LogicalKeyboardKey.info):
              () => focusMiniPlayer(),
          const SingleActivator(LogicalKeyboardKey.gameButtonY):
              () => focusMiniPlayer(),
        },
      },
      child: Scaffold(
        body: Stack(
          children: [
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    panel.withAlpha(214),
                    background,
                    background.withAlpha(236),
                  ],
                ),
              ),
              child: SafeArea(
                child: Padding(
                  padding: touchShell
                      ? EdgeInsets.zero
                      : EdgeInsets.fromLTRB(
                          compact ? 12 : 0,
                          compact ? 12 : 0,
                          compact ? 12 : 36,
                          16,
                        ),
                  child: touchShell
                      ? _mobileShell(mobileLayout, pageBody)
                      : _withSidebar(
                    compact,
                    Column(
                    children: [
                      const HomeHubButton(),
                      if (compact) ...[
                        _navigationHeader(compact, themePreset),
                        const SizedBox(height: 14),
                      ],
                      Expanded(child: pageBody),
                      const SizedBox(height: 10),
                      ValueListenableBuilder<AppUpdateView>(
                        valueListenable: AppUpdates.instance.view,
                        builder: (context, update, _) {
                          final profile = SelectedProfileScope.maybeOf(context);
                          bool canLeave() =>
                              !AppUpdates.instance.view.value.busy &&
                              !AppUpdates.instance.recoveryRequired &&
                              !StoreJob.operationActive;
                          return LauncherFooter(
                            profileName: profile?.profile.name ?? 'Profile',
                            onSwitchProfile: profile?.switchProfile,
                            blocked:
                                update.busy ||
                                AppUpdates.instance.recoveryRequired ||
                                StoreJob.operationActive ||
                                (serviceLocked && page != 3),
                            canLeave: canLeave,
                            connection: ValueListenableBuilder<String>(
                              valueListenable: DeviceConnection.instance.status,
                              builder: (context, status, _) =>
                                  OutlinedButton.icon(
                                    key: const ValueKey('footer-connection'),
                                    onPressed: !canLeave()
                                        ? null
                                        : () =>
                                              Navigator.of(context).push<void>(
                                                MaterialPageRoute<void>(
                                                  builder: (_) =>
                                                      const DeviceSetupScreen(),
                                                ),
                                              ),
                                    icon: Icon(
                                      DeviceConnection.instance.isConnected
                                          ? Icons.cloud_done_outlined
                                          : Icons.cloud_off_outlined,
                                    ),
                                    label: Text(
                                      DeviceConnection.instance.isConnected
                                          ? 'Connected'
                                          : 'Disconnected',
                                    ),
                                  ),
                            ),
                            storiesChip: OutlinedButton.icon(
                              key: const ValueKey('footer-stories'),
                              onPressed: !canLeave()
                                  ? null
                                  : () => Navigator.of(context).push<void>(
                                      MaterialPageRoute<void>(
                                        builder: (_) => MavaeStoriesScreen(
                                          profileId: widget.profileId,
                                        ),
                                      ),
                                    ),
                              icon: const Icon(Icons.auto_stories),
                              label: const Text('Read a story'),
                            ),
                            sleepChip: ListenableBuilder(
                              listenable: Listenable.merge([
                                SleepMode.instance,
                                SleepSoundsController.instance,
                              ]),
                              builder: (context, _) {
                                final sleep = SleepMode.instance;
                                final sounds = SleepSoundsController.instance;
                                final soundState = sounds.running
                                    ? ' · Sounds ${sounds.state.name}'
                                    : '';
                                final timerText = sleep.deadline == null
                                    ? 'Sleep sounds & timer$soundState'
                                    : '${sleep.remaining.inMinutes}:${(sleep.remaining.inSeconds % 60).toString().padLeft(2, '0')} left';
                                return OutlinedButton.icon(
                                  key: const ValueKey('footer-sleep-timer'),
                                  onPressed: !canLeave()
                                      ? null
                                      : _openSleepModeModal,
                                  icon: const Icon(Icons.nightlight_round),
                                  label: Text(timerText),
                                );
                              },
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  ),
                ),
              ),
            ),
            showWelcomeSplash
                ? Positioned.fill(child: _welcomeOverlay(activeProfileName))
                : const SizedBox.shrink(),
            !showWelcomeSplash && showLoginActionOverlay
                ? Positioned.fill(child: _loginActionOverlay())
                : const SizedBox.shrink(),
            if (ServiceFeatures.instance.musicOn) _buildMusicMiniPlayerOverlay(),
            _buildSleepSoundsOverlay(),
            AnimatedBuilder(
              animation: PodcastPlayback.instance,
              builder: (context, _) {
                final podcasts = PodcastPlayback.instance;
                if (!ServiceFeatures.instance.podcastsOn ||
                    podcasts.profileId != widget.profileId ||
                    podcasts.active == null) {
                  return const SizedBox.shrink();
                }
                return Positioned(
                  left: 16,
                  right: 16,
                  bottom: 76,
                  child: PodcastPlayerBar(
                    onOpenQueue: () => unawaited(showPodcastQueue(context)),
                    onOpenPodcasts: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            PodcastsScreen(profileId: widget.profileId),
                      ),
                    ),
                  ),
                );
              },
            ),
            _buildDarkScreenOverlay(),
          ],
        ),
      ),
    );
  }
}

class _PipExpandedScreen extends StatefulWidget {
  final PipPlaybackSession session;
  const _PipExpandedScreen({required this.session});

  @override
  State<_PipExpandedScreen> createState() => _PipExpandedScreenState();
}

class _PipExpandedScreenState extends State<_PipExpandedScreen> {
  Duration duration = Duration.zero;
  Duration position = Duration.zero;
  bool playing = false;
  final subscriptions = <StreamSubscription<dynamic>>[];

  @override
  void initState() {
    super.initState();
    final current = widget.session.player;
    subscriptions.add(
      current.stream.duration.listen((value) {
        if (mounted) {
          setState(() => duration = value);
        }
      }),
    );
    subscriptions.add(
      current.stream.position.listen((value) {
        if (mounted) {
          setState(() => position = value);
        }
      }),
    );
    subscriptions.add(
      current.stream.playing.listen((value) {
        if (mounted) {
          setState(() => playing = value);
        }
      }),
    );
  }

  @override
  void dispose() {
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  String _clockText(Duration value) {
    final totalSeconds = value.inSeconds.clamp(0, 359999);
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  Future<void> _togglePlayPause() async {
    if (playing) {
      await widget.session.player.pause();
    } else {
      await widget.session.player.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.session.title),
        actions: [
          IconButton(
            tooltip: 'Close playback',
            onPressed: () async {
              await PipPlaybackController.instance.close();
              if (context.mounted) {
                Navigator.of(context).pop();
              }
            },
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: DecoratedBox(
              decoration: const BoxDecoration(color: Colors.black),
              child: Center(
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Video(
                    controller: widget.session.video,
                    controls: NoVideoControls,
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Column(
              children: [
                Slider(
                  value: duration.inMilliseconds <= 0
                      ? 0
                      : position.inMilliseconds
                            .clamp(0, duration.inMilliseconds)
                            .toDouble(),
                  max: duration.inMilliseconds <= 0
                      ? 1
                      : duration.inMilliseconds.toDouble(),
                  onChanged:
                      !widget.session.seekable || duration <= Duration.zero
                      ? null
                      : (value) => unawaited(
                          widget.session.player.seek(
                            Duration(milliseconds: value.toInt()),
                          ),
                        ),
                ),
                Row(
                  children: [
                    Text(_clockText(position)),
                    const Spacer(),
                    if (widget.session.seekable && duration > Duration.zero)
                      Text(
                        '-${_clockText((duration - position).isNegative ? Duration.zero : duration - position)}',
                      ),
                    const SizedBox(width: 14),
                    IconButton.filledTonal(
                      onPressed: _togglePlayPause,
                      icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
