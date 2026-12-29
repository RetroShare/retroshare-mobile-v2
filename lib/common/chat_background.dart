import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:retroshare/common/chat_appearance.dart';

/// Background shown behind chat messages, as chosen in Chat Settings.
///
/// A soft gradient with repeating doodles on top. The doodles are a single
/// white-on-transparent tile that is tinted here, so the light and dark
/// versions share one asset.
class ChatBackground extends StatelessWidget {
  const ChatBackground({super.key, this.appearance, this.patternScale = 1});

  /// Shows this appearance instead of the chosen one, for previews.
  final ChatAppearance? appearance;

  /// Larger values make the doodles smaller, for thumbnails.
  final double patternScale;

  @override
  Widget build(BuildContext context) {
    final look = appearance ?? context.watch<ChatAppearanceController>().value;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final patternAsset = look.pattern.asset;

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomLeft,
            end: Alignment.topRight,
            colors: isDark ? look.background.dark : look.background.light,
            stops: const [0, 0.45, 1],
          ),
          image: patternAsset == null
              ? null
              : DecorationImage(
                  image: AssetImage(patternAsset),
                  repeat: ImageRepeat.repeat,
                  alignment: Alignment.topLeft,
                  scale: patternScale,
                  colorFilter: ColorFilter.mode(
                    isDark
                        ? look.background.darkPattern
                        : look.background.lightPattern,
                    BlendMode.srcIn,
                  ),
                ),
        ),
      ),
    );
  }
}
