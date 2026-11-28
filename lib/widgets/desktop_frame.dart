import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Keeps the phone-first layout readable in a desktop window.
///
/// The app was designed for Android phones. In a wide Windows (or macOS /
/// Linux) window, full-width cards and passages become very long lines, so on
/// desktop the whole app is centred in a column no wider than [maxWidth].
/// On phones and tablets, and on the web, it does nothing.
class DesktopFrame extends StatelessWidget {
  const DesktopFrame({super.key, required this.child, this.maxWidth = 760});

  final Widget child;
  final double maxWidth;

  static bool get isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  @override
  Widget build(BuildContext context) {
    if (!isDesktop) return child;
    final media = MediaQuery.of(context);
    if (media.size.width <= maxWidth) return child;
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          // Tell the app it is maxWidth wide, so anything that sizes itself
          // from MediaQuery (bottom sheets, dialogs) matches the column.
          child: MediaQuery(
            data: media.copyWith(size: Size(maxWidth, media.size.height)),
            child: ClipRect(child: child),
          ),
        ),
      ),
    );
  }
}
