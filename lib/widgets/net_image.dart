import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

import '../services/web_proxy.dart';

/// `Image.network` that also works in the web app. Pictures hosted by Jellyfin,
/// Navidrome and IPTV providers are fetched through the dashboard proxy there
/// (browsers refuse them otherwise); everywhere else it is a plain network
/// image.
class NetImage extends StatelessWidget {
  const NetImage(
    this.src, {
    super.key,
    this.width,
    this.height,
    this.fit,
    this.alignment = Alignment.center,
    this.filterQuality = FilterQuality.low,
    this.gaplessPlayback = false,
    this.errorBuilder,
    this.frameBuilder,
    this.headers,
  });

  final String src;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final AlignmentGeometry alignment;
  final FilterQuality filterQuality;
  final bool gaplessPlayback;
  final ImageErrorWidgetBuilder? errorBuilder;
  final ImageFrameBuilder? frameBuilder;
  final Map<String, String>? headers;

  Widget _image(String url) => Image.network(
    url,
    width: width,
    height: height,
    fit: fit,
    alignment: alignment,
    filterQuality: filterQuality,
    gaplessPlayback: gaplessPlayback,
    errorBuilder: errorBuilder,
    frameBuilder: frameBuilder,
    headers: headers,
  );

  @override
  Widget build(BuildContext context) {
    final target = Uri.tryParse(src);
    if (!kIsWeb || target == null || !WebProxy.instance.needsProxy(target)) {
      return _image(src);
    }
    if (WebProxy.instance.hasFreshSession) {
      return _image(WebProxy.instance.image(src));
    }
    return FutureBuilder<String?>(
      future: WebProxy.instance.ensureSession(),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return SizedBox(width: width, height: height);
        }
        return _image(WebProxy.instance.image(src));
      },
    );
  }
}
