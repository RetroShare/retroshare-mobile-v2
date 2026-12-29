import 'package:flutter/material.dart';

/// How far the tail sticks out. Bubbles without a tail keep the same gap, so
/// that all bubbles of a group line up.
const double _tailWidth = 7;

/// A rounded message bubble with a small tail at the bottom corner: on the
/// right for our own messages, on the left for incoming ones.
class ChatBubble extends StatelessWidget {
  const ChatBubble({
    super.key,
    required this.colors,
    required this.isOutgoing,
    required this.child,
    this.isFirstOfGroup = true,
    this.isLastOfGroup = true,
  });

  /// Gradient from top to bottom.
  final List<Color> colors;
  final bool isOutgoing;

  /// The first and last message of a row of messages by the same sender. Only
  /// the last one has a tail.
  final bool isFirstOfGroup;
  final bool isLastOfGroup;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _BubblePainter(
        colors: colors,
        isOutgoing: isOutgoing,
        isFirstOfGroup: isFirstOfGroup,
        hasTail: isLastOfGroup,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          isOutgoing ? 11 : 11 + _tailWidth,
          7,
          isOutgoing ? 11 + _tailWidth : 11,
          7,
        ),
        child: child,
      ),
    );
  }
}

class _BubblePainter extends CustomPainter {
  const _BubblePainter({
    required this.colors,
    required this.isOutgoing,
    required this.isFirstOfGroup,
    required this.hasTail,
  });

  final List<Color> colors;
  final bool isOutgoing;
  final bool isFirstOfGroup;
  final bool hasTail;

  static const _radius = 17.0;
  static const _groupedRadius = 6.0;

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn as an outgoing bubble, and mirrored for incoming ones.
    if (!isOutgoing) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }

    final height = size.height;
    final right = size.width - _tailWidth;
    final radius = _radius.clamp(0.0, height / 2);
    final topRight = isFirstOfGroup ? radius : _groupedRadius;

    final path = Path()
      ..moveTo(radius, 0)
      ..lineTo(right - topRight, 0)
      ..arcToPoint(Offset(right, topRight), radius: Radius.circular(topRight));
    if (hasTail) {
      path
        ..lineTo(right, height - 13)
        ..cubicTo(right, height - 6, right + 2.5, height - 2.5,
            size.width - 0.6, height - 1.2)
        ..quadraticBezierTo(size.width, height, size.width - 1.2, height);
    } else {
      path
        ..lineTo(right, height - _groupedRadius)
        ..arcToPoint(
          Offset(right - _groupedRadius, height),
          radius: const Radius.circular(_groupedRadius),
        );
    }
    path
      ..lineTo(radius, height)
      ..arcToPoint(Offset(0, height - radius), radius: Radius.circular(radius))
      ..lineTo(0, radius)
      ..arcToPoint(Offset(radius, 0), radius: Radius.circular(radius))
      ..close();

    canvas
      ..drawPath(
        path.shift(const Offset(0, 0.8)),
        Paint()
          ..color = const Color(0x2E000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.8),
      )
      ..drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: colors,
          ).createShader(Offset.zero & size),
      );
  }

  @override
  bool shouldRepaint(_BubblePainter oldDelegate) =>
      oldDelegate.colors != colors ||
      oldDelegate.isOutgoing != isOutgoing ||
      oldDelegate.isFirstOfGroup != isFirstOfGroup ||
      oldDelegate.hasTail != hasTail;
}

/// The small see-through label used for status messages, and for the time on
/// messages that have no bubble.
class ChatPill extends StatelessWidget {
  const ChatPill({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0x73000000),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Padding(
        padding:
            padding ?? const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: child,
      ),
    );
  }
}
