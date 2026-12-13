import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import '../services/android_tv_platform.dart';
import '../services/app_updates.dart';
import '../theme/millitop_visual_theme.dart';

class AppUpdateOverlay extends StatelessWidget {
  final Widget child;

  /// Forces the TV layout on or off. Null follows whether this is an Android TV.
  final bool? tv;
  const AppUpdateOverlay({super.key, required this.child, this.tv});
  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      ValueListenableBuilder<AppUpdateView>(
        valueListenable: AppUpdates.instance.view,
        builder: (context, value, _) {
          if (value.message.isEmpty) {
            return const SizedBox.shrink();
          }
          // A remote can't reach a card pinned to the corner, so on a TV the
          // offer is a centered dialog that takes focus.
          if (tv ?? AndroidTvPlatform.instance.isTv) {
            return _TvUpdateModal(value: value);
          }
          final maxWidth = MediaQuery.sizeOf(context).width;
          return Positioned(
            top: 20,
            right: 20,
            child: SafeArea(
              child: Material(
                elevation: 16,
                color: context.millitopTheme.panelColor,
                borderRadius: BorderRadius.circular(16),
                child: _UpdateCard(
                  value: value,
                  width: maxWidth < 520 ? maxWidth - 24 : 430,
                ),
              ),
            ),
          );
        },
      ),
    ],
  );
}

/// The update message, notes, progress and buttons. Shared by the corner card
/// and the TV dialog.
class _UpdateCard extends StatelessWidget {
  const _UpdateCard({
    required this.value,
    required this.width,
    this.installFocus,
    this.secondaryFocus,
  });
  final AppUpdateView value;
  final double width;
  final FocusNode? installFocus;
  final FocusNode? secondaryFocus;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    padding: const EdgeInsets.all(20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Millitop app update',
          style: TextStyle(fontSize: 23, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        Text(value.message),
        if (value.release != null) ...[
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 150),
            child: SingleChildScrollView(
              child: Text(value.release!['notes']?.toString() ?? ''),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            defaultTargetPlatform == TargetPlatform.android
                ? 'Download opens the Android installer path. Install the APK, then reopen Millitop.'
                : 'Download and install will close and restart Millitop. Windows may require administrator approval.',
          ),
        ],
        if (value.busy) ...[
          const SizedBox(height: 16),
          LinearProgressIndicator(
            value: value.progress,
            minHeight: 10,
            backgroundColor: const Color(0xFF2A2A2A),
            valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF63DFCB)),
          ),
          const SizedBox(height: 8),
          Text(
            value.progress == null
                ? 'Working…'
                : 'Progress: ${(value.progress!.clamp(0, 1) * 100).toStringAsFixed(0)}%',
            style: TextStyle(
              color: context.millitopTheme.mutedColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          children: [
            if (value.release != null)
              FilledButton(
                focusNode: installFocus,
                onPressed:
                    (value.busy || AppUpdates.instance.recoveryRequired)
                    ? null
                    : () => AppUpdates.instance.install(),
                child: Text(
                  defaultTargetPlatform == TargetPlatform.android
                      ? 'Download APK update'
                      : 'Download and install',
                ),
              ),
            if (value.release != null)
              TextButton(
                focusNode: secondaryFocus,
                onPressed: value.busy ? null : () => AppUpdates.instance.later(),
                child: const Text('Later'),
              ),
            if (value.release == null)
              TextButton(
                focusNode: secondaryFocus,
                onPressed: value.busy
                    ? null
                    : () => AppUpdates.instance.dismiss(),
                child: const Text('Close'),
              ),
          ],
        ),
      ],
    ),
  );
}

/// A centered dialog for TVs: dims the screen, takes focus so the remote
/// works, and hands focus back to where it was when it closes.
class _TvUpdateModal extends StatefulWidget {
  const _TvUpdateModal({required this.value});
  final AppUpdateView value;

  @override
  State<_TvUpdateModal> createState() => _TvUpdateModalState();
}

class _TvUpdateModalState extends State<_TvUpdateModal> {
  final _install = FocusNode(debugLabel: 'update-install');
  final _secondary = FocusNode(debugLabel: 'update-secondary');
  final _scope = FocusScopeNode(debugLabel: 'update-dialog');
  FocusNode? _previous;

  @override
  void initState() {
    super.initState();
    _previous = FocusManager.instance.primaryFocus;
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusBest());
  }

  @override
  void didUpdateWidget(covariant _TvUpdateModal oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Buttons switch on and off while a download runs; keep focus inside.
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusBest());
  }

  void _focusBest() {
    if (!mounted) return;
    if (_scope.hasFocus && FocusManager.instance.primaryFocus != _scope) {
      final current = FocusManager.instance.primaryFocus;
      if (current != null && current.canRequestFocus) return;
    }
    // A node only counts once a button is using it (a notice has no Install).
    if (_install.context != null && _install.canRequestFocus) {
      _install.requestFocus();
    } else if (_secondary.context != null && _secondary.canRequestFocus) {
      _secondary.requestFocus();
    }
  }

  @override
  void dispose() {
    final previous = _previous;
    _install.dispose();
    _secondary.dispose();
    _scope.dispose();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (previous != null && previous.context != null) {
        previous.requestFocus();
      }
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ModalBarrier(dismissible: false, color: Color(0xB3000000)),
        Center(
          child: FocusScope(
            node: _scope,
            child: Material(
              elevation: 24,
              color: context.millitopTheme.panelColor,
              borderRadius: BorderRadius.circular(20),
              child: _UpdateCard(
                value: widget.value,
                width: width < 700 ? width - 48 : 640,
                installFocus: _install,
                secondaryFocus: _secondary,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
