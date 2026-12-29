import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:retroshare/common/chat_appearance.dart';
import 'package:retroshare/common/chat_background.dart';
import 'package:retroshare/ui/room/message_delegate.dart';
import 'package:retroshare_api_wrapper/retroshare.dart';

/// A short sample chat that shows the chosen look.
class ChatAppearancePreview extends StatelessWidget {
  const ChatAppearancePreview({super.key, this.appearance});

  /// Shows this appearance instead of the chosen one.
  final ChatAppearance? appearance;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    ChatMessage message(String text, int hour, int minute,
            {required bool incoming}) =>
        ChatMessage(
          msg: text,
          incoming: incoming,
          sendTime: DateTime(now.year, now.month, now.day, hour, minute)
                  .millisecondsSinceEpoch ~/
              1000,
        );

    return Stack(
      children: [
        Positioned.fill(child: ChatBackground(appearance: appearance)),
        IgnorePointer(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 8, 6, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                MessageDelegate(
                  data: message('Good morning! 👋', 9, 41, incoming: true),
                  bubbleTitle: '',
                  isLastOfGroup: false,
                  appearance: appearance,
                ),
                MessageDelegate(
                  data: message('Do you know what time it is?', 9, 41,
                      incoming: true),
                  bubbleTitle: '',
                  isFirstOfGroup: false,
                  appearance: appearance,
                ),
                MessageDelegate(
                  data: message("It's morning in Tokyo 😎", 9, 42,
                      incoming: false),
                  bubbleTitle: '',
                  appearance: appearance,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The controls for the chat theme, our bubble color and the background.
class ChatAppearanceOptions extends StatelessWidget {
  const ChatAppearanceOptions({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<ChatAppearanceController>();
    final look = controller.value;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionTitle('Chat Theme'),
        _OptionStrip(
          height: 146,
          children: [
            for (final preset in ChatThemePreset.all)
              _OptionTile(
                label: preset.label,
                width: 88,
                isSelected: preset.appearance == look,
                onTap: () => controller.update(preset.appearance),
                child: _ThemeThumbnail(preset: preset),
              ),
          ],
        ),
        const _SectionTitle('Bubble Color'),
        _OptionStrip(
          height: 78,
          children: [
            for (final color in ChatBubbleColor.presets)
              _OptionTile(
                label: color.label,
                width: 50,
                isCircle: true,
                isSelected: color == look.bubble,
                onTap: () => controller.update(look.copyWith(bubble: color)),
                child: _ColorFill(color.colors, vertical: true),
              ),
            _OptionTile(
              label: 'Custom',
              width: 50,
              isCircle: true,
              isSelected: look.bubble.isCustom,
              onTap: () async {
                final color = await showDialog<Color>(
                  context: context,
                  builder: (_) => ChatColorDialog(
                    title: 'Bubble color',
                    initialColor: look.bubble.colors.first,
                    preview: (color) =>
                        look.copyWith(bubble: ChatBubbleColor.custom(color)),
                  ),
                );
                if (color == null) return;
                await controller.update(
                  controller.value
                      .copyWith(bubble: ChatBubbleColor.custom(color)),
                );
              },
              child: _CustomColorFill(
                look.bubble.isCustom ? look.bubble.colors.first : null,
              ),
            ),
          ],
        ),
        const _SectionTitle('Background Color'),
        _OptionStrip(
          height: 78,
          children: [
            for (final color in ChatBackgroundColor.presets)
              _OptionTile(
                label: color.label,
                width: 50,
                isCircle: true,
                isSelected: color == look.background,
                onTap: () =>
                    controller.update(look.copyWith(background: color)),
                child: _ColorFill(isDark ? color.dark : color.light),
              ),
            _OptionTile(
              label: 'Custom',
              width: 50,
              isCircle: true,
              isSelected: look.background.isCustom,
              onTap: () async {
                final colors =
                    isDark ? look.background.dark : look.background.light;
                final color = await showDialog<Color>(
                  context: context,
                  builder: (_) => ChatColorDialog(
                    title: 'Background color',
                    initialColor: colors[1],
                    preview: (color) => look.copyWith(
                      background: ChatBackgroundColor.custom(color),
                    ),
                  ),
                );
                if (color == null) return;
                await controller.update(
                  controller.value
                      .copyWith(background: ChatBackgroundColor.custom(color)),
                );
              },
              child: _CustomColorFill(
                look.background.isCustom ? look.background.light.first : null,
              ),
            ),
          ],
        ),
        const _SectionTitle('Background Pattern'),
        _OptionStrip(
          height: 106,
          children: [
            for (final pattern in ChatPattern.values)
              _OptionTile(
                label: pattern.label,
                width: 78,
                isSelected: pattern == look.pattern,
                onTap: () => controller.update(look.copyWith(pattern: pattern)),
                child: ChatBackground(
                  appearance: look.copyWith(pattern: pattern),
                  patternScale: 2,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Text(
        text,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.bold,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}

class _OptionStrip extends StatelessWidget {
  const _OptionStrip({required this.height, required this.children});

  final double height;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    // Room for the labels when the system text size is larger.
    final extra = MediaQuery.textScalerOf(context).scale(12) - 12;
    return SizedBox(
      height: height + extra.clamp(0, 24) * 1.4,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(spacing: 6, children: children),
      ),
    );
  }
}

/// A tappable swatch with a label below and a ring when it is selected.
class _OptionTile extends StatefulWidget {
  const _OptionTile({
    required this.label,
    required this.width,
    required this.isSelected,
    required this.onTap,
    required this.child,
    this.isCircle = false,
  });

  final String label;
  final double width;
  final bool isSelected;
  final VoidCallback onTap;
  final Widget child;
  final bool isCircle;

  @override
  State<_OptionTile> createState() => _OptionTileState();
}

class _OptionTileState extends State<_OptionTile> {
  @override
  void initState() {
    super.initState();
    // Open the strip at the current choice.
    if (widget.isSelected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final tile = mounted ? context.findRenderObject() : null;
        if (tile != null) {
          Scrollable.of(context).position.ensureVisible(tile, alignment: 0.5);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final _OptionTile(:label, :width, :isSelected, :isCircle) = widget;
    final scheme = Theme.of(context).colorScheme;
    final radius = isCircle ? width / 2 : 14.0;

    return Semantics(
      button: true,
      selected: isSelected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: SizedBox(
          width: width + (isCircle ? 8 : 0),
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: Container(
                    width: width,
                    height: isCircle ? width : null,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(radius),
                      border: Border.all(
                        width: 2,
                        color: isSelected ? scheme.primary : Colors.transparent,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(radius - 5),
                      child: SizedBox.expand(child: widget.child),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  color: isSelected ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemeThumbnail extends StatelessWidget {
  const _ThemeThumbnail({required this.preset});

  final ChatThemePreset preset;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    Widget bubble(List<Color> colors) => Container(
          width: 42,
          height: 20,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: colors,
            ),
          ),
        );

    return Stack(
      fit: StackFit.expand,
      children: [
        ChatBackground(appearance: preset.appearance, patternScale: 2),
        Padding(
          padding: const EdgeInsets.all(7),
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: bubble(preset.appearance.bubble.colors),
              ),
              const SizedBox(height: 5),
              Align(
                alignment: Alignment.centerLeft,
                child: bubble(
                  isDark
                      ? const [Color(0xFF2B3035), Color(0xFF2B3035)]
                      : const [Colors.white, Colors.white],
                ),
              ),
              const Spacer(),
              Text(
                preset.emoji,
                textScaler: TextScaler.noScaling,
                style: const TextStyle(fontSize: 24, height: 1.2),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ColorFill extends StatelessWidget {
  const _ColorFill(this.colors, {this.vertical = false});

  final List<Color> colors;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        gradient: LinearGradient(
          begin: vertical ? Alignment.topCenter : Alignment.bottomLeft,
          end: vertical ? Alignment.bottomCenter : Alignment.topRight,
          colors: colors,
        ),
      ),
    );
  }
}

/// The picked color, or a color wheel when no custom color is in use.
class _CustomColorFill extends StatelessWidget {
  const _CustomColorFill(this.color);

  final Color? color;

  @override
  Widget build(BuildContext context) {
    final picked = color;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: picked,
        gradient: picked != null
            ? null
            : SweepGradient(
                colors: [
                  for (var hue = 0; hue <= 360; hue += 60)
                    HSVColor.fromAHSV(1, hue % 360, 0.65, 0.9).toColor(),
                ],
              ),
      ),
      child: Icon(
        Icons.colorize_rounded,
        size: 18,
        color: picked != null && contrastRatio(Colors.white, picked) < 3
            ? Colors.black87
            : Colors.white,
      ),
    );
  }
}

/// Lets the user mix a color, and shows how the chat would look with it.
class ChatColorDialog extends StatefulWidget {
  const ChatColorDialog({
    super.key,
    required this.title,
    required this.initialColor,
    required this.preview,
  });

  final String title;
  final Color initialColor;
  final ChatAppearance Function(Color color) preview;

  @override
  State<ChatColorDialog> createState() => _ChatColorDialogState();
}

class _ChatColorDialogState extends State<ChatColorDialog> {
  late HSVColor _color = HSVColor.fromColor(widget.initialColor);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: ChatAppearancePreview(
                  appearance: widget.preview(_color.toColor()),
                ),
              ),
              const SizedBox(height: 12),
              _GradientSlider(
                label: 'Color',
                value: _color.hue / 360,
                colors: [
                  for (var hue = 0; hue <= 360; hue += 60)
                    HSVColor.fromAHSV(1, hue % 360, 1, 1).toColor(),
                ],
                onChanged: (value) =>
                    setState(() => _color = _color.withHue(value * 360)),
              ),
              _GradientSlider(
                label: 'Saturation',
                value: _color.saturation,
                colors: [
                  _color.withSaturation(0).toColor(),
                  _color.withSaturation(1).toColor(),
                ],
                onChanged: (value) =>
                    setState(() => _color = _color.withSaturation(value)),
              ),
              _GradientSlider(
                label: 'Brightness',
                value: _color.value,
                colors: [Colors.black, _color.withValue(1).toColor()],
                onChanged: (value) =>
                    setState(() => _color = _color.withValue(value)),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _color.toColor()),
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

class _GradientSlider extends StatelessWidget {
  const _GradientSlider({
    required this.label,
    required this.value,
    required this.colors,
    required this.onChanged,
  });

  final String label;
  final double value;
  final List<Color> colors;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        SizedBox(
          height: 40,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                height: 12,
                margin: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                  gradient: LinearGradient(colors: colors),
                ),
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 12,
                  activeTrackColor: Colors.transparent,
                  inactiveTrackColor: Colors.transparent,
                  thumbColor: Colors.white,
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 18),
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 11,
                    elevation: 3,
                  ),
                ),
                child: Slider(
                  value: value.clamp(0, 1),
                  semanticFormatterCallback: (value) =>
                      '$label ${(value * 100).round()} percent',
                  onChanged: onChanged,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
