import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The doodles drawn on top of a chat background. The tiles are original
/// artwork, white on transparent, and are tinted to match the background.
enum ChatPattern {
  none('None', null),
  space('Space', 'assets/chat/chat_pattern.png'),
  nature('Nature', 'assets/chat/chat_pattern_nature.png'),
  winter('Winter', 'assets/chat/chat_pattern_winter.png'),
  games('Games', 'assets/chat/chat_pattern_games.png'),
  science('Science', 'assets/chat/chat_pattern_science.png');

  const ChatPattern(this.label, this.asset);

  final String label;
  final String? asset;
}

/// The color of our own message bubbles: a top-to-bottom gradient, or a single
/// color when the user picked their own.
@immutable
class ChatBubbleColor {
  const ChatBubbleColor(this.id, this.label, this.colors);

  factory ChatBubbleColor.custom(Color color) =>
      ChatBubbleColor(_colorToId(color), 'Custom', [color, color]);

  factory ChatBubbleColor.fromId(String? id) {
    for (final preset in presets) {
      if (preset.id == id) return preset;
    }
    final color = _colorFromId(id);
    return color == null ? presets.first : ChatBubbleColor.custom(color);
  }

  final String id;
  final String label;
  final List<Color> colors;

  bool get isCustom => id.startsWith('#');

  /// White, or black on bubble colors that are too light for white text.
  Color get textColor {
    final worst = colors
        .map((color) => contrastRatio(Colors.white, color))
        .reduce(math.min);
    return worst >= 3.5 ? Colors.white : const Color(0xFF111111);
  }

  static const presets = [
    ChatBubbleColor('blue', 'Blue', [Color(0xFF2678CA), Color(0xFF2474C6)]),
    ChatBubbleColor('green', 'Green', [Color(0xFF438432), Color(0xFF2C7F52)]),
    ChatBubbleColor('ice', 'Ice', [Color(0xFF287F95), Color(0xFF4A6CB8)]),
    ChatBubbleColor('violet', 'Violet', [Color(0xFF6A5ACD), Color(0xFF3A74BE)]),
    ChatBubbleColor('teal', 'Teal', [Color(0xFF398361), Color(0xFF217E8E)]),
    ChatBubbleColor('rose', 'Rose', [Color(0xFFC15339), Color(0xFFB4487A)]),
    ChatBubbleColor('orchid', 'Orchid', [Color(0xFFB84A80), Color(0xFF8052AE)]),
    ChatBubbleColor('amber', 'Amber', [Color(0xFFA5671A), Color(0xFF9A5A2C)]),
    ChatBubbleColor('neon', 'Neon', [Color(0xFF7A4FD6), Color(0xFFC2458F)]),
    ChatBubbleColor('slate', 'Slate', [Color(0xFF5B6B7C), Color(0xFF465566)]),
  ];

  @override
  bool operator ==(Object other) => other is ChatBubbleColor && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// The colors behind the messages, with a light and a dark version. A color
/// that the user picked themselves is used as it is in both.
@immutable
class ChatBackgroundColor {
  const ChatBackgroundColor(
    this.id,
    this.label, {
    required this.light,
    required this.dark,
    required this.lightPattern,
    required this.darkPattern,
  });

  factory ChatBackgroundColor.custom(Color color) {
    final hsl = HSLColor.fromColor(color);
    final isDark = color.computeLuminance() < 0.18;
    final pattern = hsl
        .withLightness((hsl.lightness + (isDark ? 0.45 : -0.4)).clamp(0.0, 1.0))
        .toColor()
        .withValues(alpha: isDark ? 0.30 : 0.36);
    return ChatBackgroundColor(
      _colorToId(color),
      'Custom',
      light: [color, color, color],
      dark: [color, color, color],
      lightPattern: pattern,
      darkPattern: pattern,
    );
  }

  factory ChatBackgroundColor.fromId(String? id) {
    for (final preset in presets) {
      if (preset.id == id) return preset;
    }
    final color = _colorFromId(id);
    return color == null ? presets.first : ChatBackgroundColor.custom(color);
  }

  final String id;
  final String label;

  /// Gradient from the bottom left to the top right.
  final List<Color> light;
  final List<Color> dark;

  // The alpha value sets how strong the doodles look.
  final Color lightPattern;
  final Color darkPattern;

  bool get isCustom => id.startsWith('#');

  static const presets = [
    ChatBackgroundColor(
      'aurora',
      'Aurora',
      light: [Color(0xFFC3DFA3), Color(0xFF93CCC1), Color(0xFF82BCE6)],
      dark: [Color(0xFF1D3B2A), Color(0xFF12303A), Color(0xFF0C1F3D)],
      lightPattern: Color(0x5C0B4A6B),
      darkPattern: Color(0x3D9FD8E6),
    ),
    ChatBackgroundColor(
      'meadow',
      'Meadow',
      light: [Color(0xFFE3EBA6), Color(0xFFBFDD9C), Color(0xFF97CC9C)],
      dark: [Color(0xFF1B2410), Color(0xFF122013), Color(0xFF0B1A14)],
      lightPattern: Color(0x5C2C5A1E),
      darkPattern: Color(0x42B5DB8A),
    ),
    ChatBackgroundColor(
      'frost',
      'Frost',
      light: [Color(0xFFDDEBF5), Color(0xFFBBDBEE), Color(0xFFA4C6E8)],
      dark: [Color(0xFF0E1D26), Color(0xFF0D1826), Color(0xFF0C1222)],
      lightPattern: Color(0x5C24557F),
      darkPattern: Color(0x429CCDEB),
    ),
    ChatBackgroundColor(
      'twilight',
      'Twilight',
      light: [Color(0xFFDCD3F5), Color(0xFFC3C0F0), Color(0xFFA9BDED)],
      dark: [Color(0xFF1E1530), Color(0xFF151430), Color(0xFF0D1329)],
      lightPattern: Color(0x57443A8C),
      darkPattern: Color(0x42B9ACF2),
    ),
    ChatBackgroundColor(
      'lagoon',
      'Lagoon',
      light: [Color(0xFFCBE8D2), Color(0xFFA9DACF), Color(0xFF8CC8CF)],
      dark: [Color(0xFF0E211A), Color(0xFF0B1D1E), Color(0xFF091720)],
      lightPattern: Color(0x5C14595C),
      darkPattern: Color(0x4287D2C4),
    ),
    ChatBackgroundColor(
      'sunset',
      'Sunset',
      light: [Color(0xFFFBDDB6), Color(0xFFF6C2B4), Color(0xFFE9AFC6)],
      dark: [Color(0xFF2B1810), Color(0xFF26131A), Color(0xFF1D0F20)],
      lightPattern: Color(0x57853A3E),
      darkPattern: Color(0x42F0AD9A),
    ),
    ChatBackgroundColor(
      'sand',
      'Sand',
      light: [Color(0xFFF1E6CB), Color(0xFFE8D8B5), Color(0xFFDFC9A6)],
      dark: [Color(0xFF231C10), Color(0xFF1C1710), Color(0xFF15120E)],
      lightPattern: Color(0x52694A1C),
      darkPattern: Color(0x3DDDBF85),
    ),
    ChatBackgroundColor(
      'plain',
      'Plain',
      light: [Color(0xFFE9EDF0), Color(0xFFE9EDF0), Color(0xFFE9EDF0)],
      dark: [Color(0xFF000000), Color(0xFF000000), Color(0xFF000000)],
      lightPattern: Color(0x33526270),
      darkPattern: Color(0x3892A3B3),
    ),
  ];

  @override
  bool operator ==(Object other) =>
      other is ChatBackgroundColor && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// How chats look: our bubble color, the background color and its doodles.
@immutable
class ChatAppearance {
  const ChatAppearance({
    required this.bubble,
    required this.background,
    required this.pattern,
  });

  final ChatBubbleColor bubble;
  final ChatBackgroundColor background;
  final ChatPattern pattern;

  ChatAppearance copyWith({
    ChatBubbleColor? bubble,
    ChatBackgroundColor? background,
    ChatPattern? pattern,
  }) {
    return ChatAppearance(
      bubble: bubble ?? this.bubble,
      background: background ?? this.background,
      pattern: pattern ?? this.pattern,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ChatAppearance &&
      other.bubble == bubble &&
      other.background == background &&
      other.pattern == pattern;

  @override
  int get hashCode => Object.hash(bubble, background, pattern);
}

/// A ready-made combination of bubble color and background.
class ChatThemePreset {
  ChatThemePreset(
    this.label,
    this.emoji, {
    required String bubble,
    required String background,
    required ChatPattern pattern,
  }) : appearance = ChatAppearance(
          bubble: ChatBubbleColor.fromId(bubble),
          background: ChatBackgroundColor.fromId(background),
          pattern: pattern,
        );

  final String label;
  final String emoji;
  final ChatAppearance appearance;

  /// The first one is the default.
  static final all = [
    ChatThemePreset('Cosmos', '🚀',
        bubble: 'blue', background: 'aurora', pattern: ChatPattern.space),
    ChatThemePreset('Garden', '🌿',
        bubble: 'green', background: 'meadow', pattern: ChatPattern.nature),
    ChatThemePreset('Winter', '⛄',
        bubble: 'ice', background: 'frost', pattern: ChatPattern.winter),
    ChatThemePreset('Crystal', '💎',
        bubble: 'violet', background: 'twilight', pattern: ChatPattern.space),
    ChatThemePreset('Lab', '🔬',
        bubble: 'teal', background: 'lagoon', pattern: ChatPattern.science),
    ChatThemePreset('Tulip', '🌷',
        bubble: 'rose', background: 'sunset', pattern: ChatPattern.nature),
    ChatThemePreset('Orchid', '💜',
        bubble: 'orchid', background: 'twilight', pattern: ChatPattern.nature),
    ChatThemePreset('Autumn', '🍂',
        bubble: 'amber', background: 'sand', pattern: ChatPattern.nature),
    ChatThemePreset('Arcade', '🎮',
        bubble: 'neon', background: 'twilight', pattern: ChatPattern.games),
    ChatThemePreset('Simple', '🏠',
        bubble: 'blue', background: 'plain', pattern: ChatPattern.none),
  ];
}

/// Holds the chosen [ChatAppearance] and remembers it between app starts.
class ChatAppearanceController extends ChangeNotifier {
  ChatAppearanceController([ChatAppearance? initial])
      : _value = initial ?? ChatThemePreset.all.first.appearance;

  static const _bubbleKey = 'chat_bubble_color';
  static const _backgroundKey = 'chat_background_color';
  static const _patternKey = 'chat_background_pattern';

  ChatAppearance _value;
  ChatAppearance get value => _value;

  static Future<ChatAppearanceController> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Left over from the old Standard / Compact bubble setting.
      await prefs.remove('chat_bubble_style');

      final patternName = prefs.getString(_patternKey);
      return ChatAppearanceController(
        ChatAppearance(
          bubble: ChatBubbleColor.fromId(prefs.getString(_bubbleKey)),
          background:
              ChatBackgroundColor.fromId(prefs.getString(_backgroundKey)),
          pattern: ChatPattern.values.firstWhere(
            (pattern) => pattern.name == patternName,
            orElse: () => ChatPattern.space,
          ),
        ),
      );
    } catch (e) {
      debugPrint('Error loading chat appearance: $e');
      return ChatAppearanceController();
    }
  }

  Future<void> update(ChatAppearance value) async {
    if (value == _value) return;
    _value = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_bubbleKey, value.bubble.id);
      await prefs.setString(_backgroundKey, value.background.id);
      await prefs.setString(_patternKey, value.pattern.name);
    } catch (e) {
      debugPrint('Error saving chat appearance: $e');
    }
  }
}

/// WCAG contrast between two opaque colors, from 1 (same) to 21.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

String _colorToId(Color color) =>
    '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

Color? _colorFromId(String? id) {
  if (id == null || !RegExp(r'^#[0-9a-f]{6}$').hasMatch(id)) return null;
  return Color(0xFF000000 | int.parse(id.substring(1), radix: 16));
}
