import 'package:flutter/material.dart';

/// Default background shown behind chat messages.
///
/// A soft green-to-blue gradient with repeating space doodles on top. The
/// doodles are a single white-on-transparent tile that is tinted here, so the
/// light and dark versions share one asset (assets/chat/chat_pattern.png).
class ChatBackground extends StatelessWidget {
  const ChatBackground({super.key});

  static const _lightGradient = [
    Color(0xFFC3DFA3),
    Color(0xFF93CCC1),
    Color(0xFF82BCE6),
  ];
  static const _darkGradient = [
    Color(0xFF1D3B2A),
    Color(0xFF12303A),
    Color(0xFF0C1F3D),
  ];

  // The alpha value sets how strong the doodles look.
  static const _lightPattern = Color(0x5C0B4A6B);
  static const _darkPattern = Color(0x3D9FD8E6);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomLeft,
            end: Alignment.topRight,
            colors: isDark ? _darkGradient : _lightGradient,
            stops: const [0, 0.45, 1],
          ),
          image: DecorationImage(
            image: const AssetImage('assets/chat/chat_pattern.png'),
            repeat: ImageRepeat.repeat,
            alignment: Alignment.topLeft,
            colorFilter: ColorFilter.mode(
              isDark ? _darkPattern : _lightPattern,
              BlendMode.srcIn,
            ),
          ),
        ),
      ),
    );
  }
}
