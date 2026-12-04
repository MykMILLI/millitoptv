bool isBrowserFullscreen() => false;

Future<void> setBrowserFullscreen(bool value) async {}

/// Returns a function that stops listening.
void Function() listenBrowserFullscreen(void Function(bool value) onChange) =>
    () {};
