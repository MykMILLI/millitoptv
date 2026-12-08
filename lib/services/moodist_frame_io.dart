import 'package:flutter/widgets.dart';

bool get moodistFrameSupported => false;

Widget moodistFrame(String url) => const SizedBox.shrink();

void Function() listenMoodist(
  String origin,
  void Function(Map<String, dynamic> message) onMessage,
) => () {};

void postToMoodist(String origin, Map<String, dynamic> message) {}

/// Starts a browser download of [url]. Web only.
void startBrowserDownload(String url, String fileName) {}

/// [path] resolved against the page the app was loaded from. Web only.
String assetUrlOnPage(String path) => path;
