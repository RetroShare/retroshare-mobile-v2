import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:image_gallery_saver_plus/image_gallery_saver_plus.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';
import 'package:retroshare/common/chat_appearance.dart';
import 'package:retroshare/common/download_folder.dart';
import 'package:retroshare/provider/room.dart';
import 'package:retroshare/ui/room/chat_bubble.dart';
import 'package:retroshare/ui/room/voice_message_widget.dart';
import 'package:retroshare_api_wrapper/retroshare.dart';
import 'package:video_player/video_player.dart';

int emojiOnlyMessageCount(String message) {
  final content = message.trim();
  if (content.isEmpty || content.contains('<') || content.contains('>')) {
    return 0;
  }

  var count = 0;
  for (final character in content.characters) {
    if (character.trim().isEmpty) continue;
    if (!_isEmojiCharacter(character)) return 0;
    count++;
  }
  return count;
}

bool _isEmojiCharacter(String character) {
  var hasEmojiBase = false;
  for (final rune in character.runes) {
    if ((rune >= 0x1F000 && rune <= 0x1FAFF) ||
        (rune >= 0x2600 && rune <= 0x27BF) ||
        (rune >= 0x2300 && rune <= 0x23FF) ||
        rune == 0x00A9 ||
        rune == 0x00AE ||
        rune == 0x2122 ||
        rune == 0x3030 ||
        rune == 0x303D ||
        rune == 0x3297 ||
        rune == 0x3299) {
      hasEmojiBase = true;
      continue;
    }

    final isEmojiComponent = rune == 0x200D ||
        rune == 0x20E3 ||
        (rune >= 0xFE00 && rune <= 0xFE0F) ||
        (rune >= 0xE0020 && rune <= 0xE007F) ||
        (rune >= 0x1F3FB && rune <= 0x1F3FF) ||
        (rune >= 0x30 && rune <= 0x39) ||
        rune == 0x23 ||
        rune == 0x2A;
    if (!isEmojiComponent) return false;
  }
  return hasEmojiBase || character.runes.contains(0x20E3);
}

double? emojiOnlyMessageFontSize(String message) {
  switch (emojiOnlyMessageCount(message)) {
    case 1:
      return 96;
    case 2:
      return 64;
    case 3:
      return 52;
    case 4:
      return 44;
    case 5:
      return 38;
    default:
      return emojiOnlyMessageCount(message) > 5 ? 28 : null;
  }
}

final _cssFontDeclaration = RegExp(
  r"""(?<![\w-])font(?:-size|-family)?\s*:(?:"[^"]*"|'[^']*'|[^;}"'])*;?""",
  caseSensitive: false,
);

/// Removes the font and text size that the sender's client put in the message.
///
/// RetroShare desktop sends chat messages as HTML that includes the sender's
/// own font settings, which made incoming text look smaller than ours. Bold,
/// italic, colours and links are kept.
String removeSenderFonts(String content) {
  if (!content.contains(RegExp('<[^>]*font|<style', caseSensitive: false))) {
    return content;
  }

  final document = html_parser.parse(content);
  for (final element in document.querySelectorAll('[style]')) {
    element.attributes['style'] =
        element.attributes['style']!.replaceAll(_cssFontDeclaration, '');
  }
  for (final element in document.querySelectorAll('style')) {
    element.text = element.text.replaceAll(_cssFontDeclaration, '');
  }
  for (final element in document.querySelectorAll('font')) {
    element.attributes
      ..remove('size')
      ..remove('face');
  }
  return document.outerHtml;
}

final _cssColorDeclaration = RegExp(
  r"""(?<![\w-])(background-)?color\s*:\s*([^;}"']+);?""",
  caseSensitive: false,
);

/// Drops the sender's text colors that can't be read on [background], such as
/// black text on a dark bubble, and their background colors.
String removeUnreadableColors(String content, Color background) {
  if (!content.contains(RegExp('<[^>]*color|<style', caseSensitive: false))) {
    return content;
  }

  bool isReadable(String value) {
    final color = _parseHtmlColor(value);
    return color != null && contrastRatio(color, background) >= 3;
  }

  String clean(String css) => css.replaceAllMapped(
        _cssColorDeclaration,
        (match) => match.group(1) == null && isReadable(match.group(2)!)
            ? match.group(0)!
            : '',
      );

  final document = html_parser.parse(content);
  for (final element in document.querySelectorAll('[style]')) {
    element.attributes['style'] = clean(element.attributes['style']!);
  }
  for (final element in document.querySelectorAll('style')) {
    element.text = clean(element.text);
  }
  for (final element in document.querySelectorAll('[color]')) {
    if (!isReadable(element.attributes['color']!)) {
      element.attributes.remove('color');
    }
  }
  for (final element in document.querySelectorAll('[bgcolor]')) {
    element.attributes.remove('bgcolor');
  }
  return document.outerHtml;
}

const _htmlColorNames = {
  'black': 0x000000,
  'white': 0xFFFFFF,
  'gray': 0x808080,
  'grey': 0x808080,
  'silver': 0xC0C0C0,
  'red': 0xFF0000,
  'maroon': 0x800000,
  'orange': 0xFFA500,
  'yellow': 0xFFFF00,
  'olive': 0x808000,
  'lime': 0x00FF00,
  'green': 0x008000,
  'aqua': 0x00FFFF,
  'cyan': 0x00FFFF,
  'teal': 0x008080,
  'blue': 0x0000FF,
  'navy': 0x000080,
  'fuchsia': 0xFF00FF,
  'magenta': 0xFF00FF,
  'purple': 0x800080,
};

Color? _parseHtmlColor(String value) {
  final text = value.trim().toLowerCase();
  final named = _htmlColorNames[text];
  if (named != null) return Color(0xFF000000 | named);

  final hex = RegExp(r'^#([0-9a-f]{3}|[0-9a-f]{6})$').firstMatch(text);
  if (hex != null) {
    var digits = hex.group(1)!;
    if (digits.length == 3) {
      digits = digits.split('').map((digit) => digit * 2).join();
    }
    return Color(0xFF000000 | int.parse(digits, radix: 16));
  }

  final rgb =
      RegExp(r'^rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)$').firstMatch(text);
  if (rgb == null) return null;
  return Color.fromARGB(
    255,
    int.parse(rgb.group(1)!),
    int.parse(rgb.group(2)!),
    int.parse(rgb.group(3)!),
  );
}

/// Marks the end of the text, where room is kept free for the time.
const _timeSpacerTag = 'rs-time';

/// Puts the time spacer behind the last piece of text, inside its paragraph,
/// so that the time shares the last line when there is room for it.
String _addTimeSpacer(String content) {
  const textTags = {
    'b', 'big', 'blockquote', 'center', 'code', 'del', 'div', 'em', 'font', //
    'i', 'li', 'ol', 'p', 'pre', 's', 'small', 'span', 'strong', 'u', 'ul',
  };
  final document = html_parser.parse(content);
  var parent = document.body!;
  while (true) {
    // Skip the line breaks that some clients put at the end.
    while (parent.nodes.isNotEmpty && _isBlankNode(parent.nodes.last)) {
      parent.nodes.last.remove();
    }
    final last = parent.nodes.isEmpty ? null : parent.nodes.last;
    if (last is! dom.Element || !textTags.contains(last.localName)) break;
    parent = last;
  }
  parent.append(dom.Element.tag(_timeSpacerTag));
  return document.outerHtml;
}

bool _isBlankNode(dom.Node node) =>
    (node is dom.Text && node.text.trim().isEmpty) ||
    (node is dom.Element && node.localName == 'br');

/// Colors for sender names in rooms, readable on incoming bubbles.
const _lightNameColors = [
  Color(0xFFC03D33),
  Color(0xFFB0600F),
  Color(0xFF8544D6),
  Color(0xFF2F7D1F),
  Color(0xFF0E7C8C),
  Color(0xFF2670B5),
  Color(0xFFBD3D70),
];
const _darkNameColors = [
  Color(0xFFFF8A80),
  Color(0xFFFFB266),
  Color(0xFFC3A1FF),
  Color(0xFF93D982),
  Color(0xFF6FD6DE),
  Color(0xFF7FC0FF),
  Color(0xFFFF93BC),
];

class MessageDelegate extends StatelessWidget {
  const MessageDelegate({
    super.key,
    required this.data,
    required this.bubbleTitle,
    this.isFirstOfGroup = true,
    this.isLastOfGroup = true,
    this.appearance,
  });

  final String bubbleTitle;
  final ChatMessage data;

  /// The first and last message of a row of messages by the same sender.
  final bool isFirstOfGroup;
  final bool isLastOfGroup;

  /// Shows this appearance instead of the chosen one, for previews.
  final ChatAppearance? appearance;

  @override
  Widget build(BuildContext context) {
    final timeStampMillis = (data.recvTime ?? data.sendTime ?? 0) * 1000;
    final messageTime = DateTime.fromMillisecondsSinceEpoch(timeStampMillis);
    final formattedTime =
        '${messageTime.hour.toString().padLeft(2, '0')}:${messageTime.minute.toString().padLeft(2, '0')}';

    final messageContent = data.msg ?? '';
    final isOutgoing = !(data.incoming ?? true);
    final isLobby = data.isLobbyMessage();

    // RetroShare Chat Flags
    const rsChatFlagsHistory = 0x0004;
    const rsChatFlagsSystem = 0x0008;

    final isHistory = ((data.chatflags ?? 0) & rsChatFlagsHistory) != 0;
    final isSystem = ((data.chatflags ?? 0) & rsChatFlagsSystem) != 0;
    // The offline (not delivered) state only applies to one-to-one chats.
    final isNotDelivered =
        isOutgoing && !isLobby && !isHistory && data.online == false;

    if (isSystem) return _buildSystemMessage(messageContent, formattedTime);

    final look =
        appearance ?? context.watch<ChatAppearanceController>().value;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = isOutgoing
        ? look.bubble.colors
        : isDark
            ? const [Color(0xFF212529), Color(0xFF212529)]
            : const [Colors.white, Colors.white];
    final textColor = isOutgoing
        ? look.bubble.textColor
        : isDark
            ? Colors.white
            : const Color(0xFF111111);

    // In rooms, say who wrote it. One-to-one chats have the name on top.
    final showName = isLobby && !isOutgoing && isFirstOfGroup;

    // Large emoji and stickers stand on the background without a bubble.
    final Widget message;
    if (emojiOnlyMessageCount(messageContent) > 0 ||
        _isSticker(messageContent)) {
      message = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment:
            isOutgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (showName)
            ChatPill(child: _buildName(_darkNameColors, maxLines: 1)),
          _buildHtmlContent(context, messageContent, textColor),
          ChatPill(child: _buildTime(formattedTime, Colors.white)),
        ],
      );
    } else {
      final time = _buildTime(
        formattedTime,
        textColor.withValues(alpha: isOutgoing ? 0.8 : 0.6),
      );
      message = ChatBubble(
        colors: colors,
        isOutgoing: isOutgoing,
        isFirstOfGroup: isFirstOfGroup,
        isLastOfGroup: isLastOfGroup,
        child: Stack(
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showName)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: _buildName(
                      isDark ? _darkNameColors : _lightNameColors,
                    ),
                  ),
                _buildHtmlContent(
                  context,
                  _addTimeSpacer(
                    removeUnreadableColors(messageContent, colors.last),
                  ),
                  textColor,
                  timeSpacer: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: time,
                  ),
                ),
              ],
            ),
            Positioned(right: 0, bottom: 0, child: time),
          ],
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(top: isFirstOfGroup ? 6 : 2),
      child: Row(
        mainAxisAlignment:
            isOutgoing ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // Keeps the other side of the chat free, also on wide screens.
          if (isOutgoing) const SizedBox(width: 48),
          if (isNotDelivered)
            const Padding(
              padding: EdgeInsets.only(right: 6, bottom: 6),
              child: Tooltip(
                message: 'Not delivered, the contact is offline',
                child: CircleAvatar(
                  radius: 10,
                  backgroundColor: Colors.white,
                  child: Icon(Icons.error, size: 20, color: Color(0xFFD43D3D)),
                ),
              ),
            ),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: message,
            ),
          ),
          if (!isOutgoing) const SizedBox(width: 48),
        ],
      ),
    );
  }

  Widget _buildSystemMessage(String content, String time) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 24),
      child: Center(
        child: ChatPill(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: Text(
            '${_plainText(content)} · $time',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildName(List<Color> palette, {int maxLines = 2}) {
    // Colored by ID, so it stays the same when the name is looked up later.
    final seed = data.lobbyPeerGxsId ?? bubbleTitle;
    final index = seed.codeUnits.fold<int>(0, (sum, unit) => sum + unit);
    return Text(
      bubbleTitle,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.bold,
        color: palette[index % palette.length],
      ),
    );
  }

  Widget _buildTime(String time, Color color) =>
      Text(time, style: TextStyle(fontSize: 11, height: 1.2, color: color));

  bool _isSticker(String content) =>
      RegExp('<img[^>]*(data-rs-sticker="1"|alt="Sticker")',
              caseSensitive: false)
          .hasMatch(content) &&
      _plainText(content).trim().isEmpty;

  Widget _buildHtmlContent(
      BuildContext context, String content, Color textColor,
      {Widget? timeSpacer}) {
    var processedContent = removeSenderFonts(content);
    final emojiFontSize = emojiOnlyMessageFontSize(content);
    final fileFontRegex = RegExp(
      r'(<a[^>]*href=[^>]*retroshare://file[^>]*>.*?</a>)[^<]*(<(font|span)[^>]*>)?\(\s*\d+([.,]\d+)?\s*(B|KB|MB|GB|TB)\s*\)(</(font|span)>)?',
      caseSensitive: false,
    );
    processedContent =
        processedContent.replaceAllMapped(fileFontRegex, (match) {
      return match.group(1) ?? '';
    });

    // Ensure all retroshare file links have the class for block layout styling
    final fileLinkRegex = RegExp('<a([^>]*href=[^>]*retroshare://file[^>]*)>',
        caseSensitive: false);
    processedContent =
        processedContent.replaceAllMapped(fileLinkRegex, (match) {
      final attrs = match.group(1) ?? '';
      final isVoice = attrs.contains('voice_msg_') || attrs.contains('.m4a');
      final className = isVoice ? 'rs-voice-link rs-file-link' : 'rs-file-link';
      if (!attrs.contains('class=')) {
        return '<a class="$className"$attrs>';
      }
      return match.group(0) ?? '';
    });

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: () => _copyMessageText(context),
      child: Html(
        data: processedContent,
        shrinkWrap: true,
        extensions: [
        if (timeSpacer != null)
          TagExtension(
            tagsToExtend: {_timeSpacerTag},
            child: Visibility(
              visible: false,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: timeSpacer,
            ),
          ),
        TagExtension(
          tagsToExtend: {'img'},
          builder: (extensionContext) {
            final src = extensionContext.attributes['src'];
            if (src != null && src.contains('base64,')) {
              try {
                final base64Data = src.split('base64,').last;
                final decodedBytes = base64Decode(base64Data.trim());
                final isSticker =
                    extensionContext.attributes['data-rs-sticker'] == '1' ||
                        extensionContext.attributes['alt'] == 'Sticker';
                final image = Image.memory(
                  decodedBytes,
                  width: isSticker ? 180 : null,
                  height: isSticker ? 180 : null,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  errorBuilder: (context, error, stackTrace) {
                    debugPrint('Error building image: $error');
                    return const Icon(Icons.broken_image);
                  },
                );
                return GestureDetector(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => FullScreenPictureViewer(
                          imageBytes: decodedBytes,
                        ),
                      ),
                    );
                  },
                  child: isSticker
                      ? SizedBox(width: 180, height: 180, child: image)
                      : image,
                );
              } catch (e) {
                debugPrint('Error decoding base64 image: $e');
              }
            }
            return const SizedBox.shrink();
          },
        ),
        TagExtension(
          tagsToExtend: {'a'},
          builder: (extensionContext) {
            final href = extensionContext.attributes['href'];
            if (href != null && href.contains('retroshare://file')) {
              var name = 'Unknown file';
              var size = 0;
              var hash = '';
              List<int>? waveform;

              if (href.startsWith('retroshare://file?')) {
                try {
                  final uri = Uri.parse(href);
                  name = Uri.decodeComponent(
                      uri.queryParameters['name'] ?? 'Unknown file');
                  size = int.tryParse(uri.queryParameters['size'] ?? '0') ?? 0;
                  hash = uri.queryParameters['hash'] ?? '';
                  final waveformStr = uri.queryParameters['waveform'];
                  if (waveformStr != null && waveformStr.isNotEmpty) {
                    waveform = waveformStr
                        .split(',')
                        .map((s) => int.tryParse(s) ?? 0)
                        .toList();
                  }
                } catch (e) {
                  debugPrint('Error parsing retroshare link Uri: $e');
                }
              } else if (href.contains('|')) {
                final parts = href.split('|');
                if (parts.length >= 4) {
                  name = parts[1];
                  size = int.tryParse(parts[2]) ?? 0;
                  hash = parts[3];
                }
              }

              if (hash.isNotEmpty) {
                final isVoice =
                    name.startsWith('voice_msg_') || name.endsWith('.m4a');
                if (isVoice) {
                  return VoiceMessageWidget(
                    name: name,
                    size: size,
                    hash: hash,
                    foregroundColor: textColor,
                    waveform: waveform,
                  );
                }
                return FileAttachmentWidget(
                  name: name,
                  size: size,
                  hash: hash,
                  foregroundColor: textColor,
                );
              }
            }
            final text = extensionContext.element?.text ?? href ?? '';
            return Text(
              text,
              style: TextStyle(
                color: textColor,
                decoration: TextDecoration.underline,
              ),
            );
          },
        ),
        ],
      style: {
        'body': Style(
          margin: Margins.zero,
          padding: HtmlPaddings.zero,
          fontSize: FontSize(
            emojiFontSize ??
                Theme.of(context).textTheme.bodyMedium?.fontSize ??
                14,
          ),
          lineHeight: emojiFontSize == null ? null : const LineHeight(1.2),
          color: textColor,
        ),
        'p': Style(margin: Margins.zero),
        '.rs-file-link': Style(
          margin: Margins.zero,
          padding: HtmlPaddings.zero,
          display: Display.block,
        ),
        '.rs-voice-link': Style(
          margin: Margins.zero,
          padding: HtmlPaddings.zero,
          display: Display.block,
        ),
        'img': Style(
          width: Width(100, Unit.percent),
          height: Height.auto(),
        ),
      },
      ),
    );
  }

  String _plainText(String html) {
    final hasHtmlTags = RegExp(
      r'</?(?:a|br|font|img|p|span)\b[^>]*>',
      caseSensitive: false,
    ).hasMatch(html);
    if (!hasHtmlTags) return html;
    return html_parser
            .parse(
              html
                  .replaceAll(
                    RegExp(r'<br\s*/?>', caseSensitive: false),
                    '\n',
                  )
                  .replaceAll(
                    RegExp(r'</p\s*>', caseSensitive: false),
                    '\n',
                  ),
            )
            .body
            ?.text ??
        '';
  }

  Future<void> _copyMessageText(BuildContext context) async {
    final text = _plainText(data.msg ?? '');
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Message copied'),
        duration: Duration(seconds: 1),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

class FullScreenPictureViewer extends StatelessWidget {
  const FullScreenPictureViewer({super.key, required this.imageBytes});

  final Uint8List imageBytes;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Center(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 4,
              child: Image.memory(
                imageBytes,
                fit: BoxFit.contain,
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.of(context).padding.top + 10,
            left: 10,
            child: CircleAvatar(
              backgroundColor: Colors.black54,
              child: IconButton(
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class FileAttachmentWidget extends StatefulWidget {
  const FileAttachmentWidget({
    super.key,
    required this.name,
    required this.size,
    required this.hash,
    required this.foregroundColor,
  });

  final String name;
  final int size;
  final String hash;
  final Color foregroundColor;

  @override
  State<FileAttachmentWidget> createState() => _FileAttachmentWidgetState();
}

class _FileAttachmentWidgetState extends State<FileAttachmentWidget> {
  Timer? _statusTimer;
  bool _isChecking = true;
  bool _isDownloading = false;
  bool _isCompleted = false;
  double _progress = 0;
  String _statusText = '';
  String? _localPath;

  @override
  void initState() {
    super.initState();
    _checkStatus();
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    super.dispose();
  }

  Future<void> _checkStatus() async {
    if (!mounted) return;
    try {
      final lobbyProvider = Provider.of<RoomChatLobby>(context, listen: false);
      final authToken = lobbyProvider.authToken;

      final detailsResp = await rsApiCall(
        '/rsFiles/FileDetails',
        authToken: authToken,
        params: {
          'hash': widget.hash,
          'hintflags': 62,
        },
      );

      final retval = detailsResp['retval'];
      final hasDetails =
          (retval is bool && retval) || (retval is int && retval == 1);

      if (hasDetails && detailsResp['info'] != null) {
        final info = detailsResp['info'] as Map;
        final downloadStatus = info['downloadStatus'] as int? ?? 0;
        final dirPath = info['path'] as String? ?? '';
        final fname = info['fname'] as String? ?? widget.name;

        final fullPath =
            DownloadFolder.resolveFilePath(dirPath, [fname, widget.name]);

        final fileExists = fullPath.isNotEmpty && File(fullPath).existsSync();

        if (downloadStatus == 1 ||
            downloadStatus == 4 ||
            (downloadStatus == 0 && fileExists)) {
          final wasCompleted = _isCompleted;
          final wasChecking = _isChecking;

          if (mounted) {
            setState(() {
              _isChecking = false;
              _isDownloading = false;
              _isCompleted = true;
              _localPath = fullPath;
              _statusText = DownloadFolder.isPublic(fullPath)
                  ? 'Saved in ${DownloadFolder.displayName}'
                  : 'Completed';
            });
          }
          _statusTimer?.cancel();
          _statusTimer = null;

          // Auto-save to gallery if this is the first time we detect completion,
          // it's a media file, and we didn't just load it as already completed on start.
          if (!wasCompleted && !wasChecking && _isMediaFile(fname)) {
            unawaited(_saveToGallery());
          }
        } else if (downloadStatus == 3 ||
            downloadStatus == 5 ||
            downloadStatus == 2 ||
            downloadStatus == 7) {
          final transferedVal = info['transfered'];
          var transfered = 0;
          if (transferedVal is int) {
            transfered = transferedVal;
          } else if (transferedVal is Map) {
            final xstr = transferedVal['xstr64'] as String?;
            if (xstr != null) {
              transfered = int.tryParse(xstr) ?? 0;
            }
          }

          final sizeVal = info['size'];
          var totalSize = widget.size;
          if (sizeVal is int) {
            totalSize = sizeVal;
          } else if (sizeVal is Map) {
            final xstr = sizeVal['xstr64'] as String?;
            if (xstr != null) {
              totalSize = int.tryParse(xstr) ?? widget.size;
            }
          }

          var pct = 0.0;
          if (totalSize > 0) {
            pct = transfered / totalSize;
          }

          final speed = info['tfRate'] as double? ?? 0.0;

          if (mounted) {
            setState(() {
              _isChecking = false;
              _isDownloading = true;
              _isCompleted = false;
              _progress = pct;
              _statusText =
                  'Downloading ${(pct * 100).toStringAsFixed(1)}% (${speed.toStringAsFixed(1)} KB/s)';
            });
          }

          _startTimer();
        } else {
          if (mounted) {
            setState(() {
              _isChecking = false;
              _isDownloading = false;
              _isCompleted = false;
              _statusText = 'Paused/Failed';
            });
          }
          _statusTimer?.cancel();
          _statusTimer = null;
        }
      } else {
        if (mounted) {
          setState(() {
            _isChecking = false;
            _isDownloading = false;
            _isCompleted = false;
            _statusText = '';
          });
        }
        _statusTimer?.cancel();
        _statusTimer = null;
      }
    } catch (e) {
      debugPrint('Error checking file status: $e');
    }
  }

  void _startTimer() {
    if (_statusTimer != null) return;
    _statusTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _checkStatus();
    });
  }

  Future<void> _startDownload() async {
    try {
      final lobbyProvider = Provider.of<RoomChatLobby>(context, listen: false);
      final authToken = lobbyProvider.authToken;

      final response = await rsApiCall(
        '/rsFiles/FileRequest',
        authToken: authToken,
        params: {
          'fileName': DownloadFolder.safeFileName(widget.name),
          'hash': widget.hash,
          'size': {
            'xstr64': widget.size.toString(),
            'xint64': widget.size,
          },
          'destPath': '',
          'flags': 0x00000040,
          'srcIds': [],
        },
      );

      final retval = response['retval'];
      final success =
          (retval is bool && retval) || (retval is int && retval == 1);

      if (success) {
        setState(() {
          _isDownloading = true;
          _statusText = 'Starting download...';
        });
        unawaited(_checkStatus());
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to request file download.')),
        );
      }
    } catch (e) {
      debugPrint('Error starting download: $e');
    }
  }

  Future<void> _cancelDownload() async {
    try {
      final lobbyProvider = Provider.of<RoomChatLobby>(context, listen: false);
      final authToken = lobbyProvider.authToken;

      final response = await rsApiCall(
        '/rsFiles/FileCancel',
        authToken: authToken,
        params: {'hash': widget.hash},
      );

      final retval = response['retval'];
      final success =
          (retval is bool && retval) || (retval is int && retval == 1);

      if (success) {
        _statusTimer?.cancel();
        _statusTimer = null;
        setState(() {
          _isDownloading = false;
          _statusText = 'Download cancelled';
        });
        unawaited(_checkStatus());
      }
    } catch (e) {
      debugPrint('Error cancelling download: $e');
    }
  }

  Future<void> _openFile() async {
    final path = _localPath;
    if (path == null || path.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Local file path is missing.')),
      );
      return;
    }

    try {
      final file = File(path);
      if (!file.existsSync()) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('File not found on disk at: $path')),
        );
        return;
      }

      final result = await OpenFilex.open(path);
      if (result.type != ResultType.done) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open file: ${result.message}')),
        );
      }
    } catch (e) {
      debugPrint('Error opening file: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error opening file: $e')),
      );
    }
  }

  bool _isMediaFile(String filename) {
    final nameLower = filename.toLowerCase();
    return nameLower.endsWith('.jpg') ||
        nameLower.endsWith('.jpeg') ||
        nameLower.endsWith('.png') ||
        nameLower.endsWith('.gif') ||
        nameLower.endsWith('.webp') ||
        nameLower.endsWith('.bmp') ||
        nameLower.endsWith('.mp4') ||
        nameLower.endsWith('.mov') ||
        nameLower.endsWith('.mkv') ||
        nameLower.endsWith('.avi');
  }

  Future<void> _saveToGallery() async {
    final path = _localPath;
    if (path == null || path.isEmpty) {
      await Fluttertoast.showToast(msg: 'Local file path is missing.');
      return;
    }

    try {
      final file = File(path);
      if (!file.existsSync()) {
        await Fluttertoast.showToast(msg: 'File not found on disk.');
        return;
      }

      final result = await ImageGallerySaverPlus.saveFile(path);
      if (result != null &&
          (result['isSuccess'] == true || result['isSuccess'] == 'true')) {
        await Fluttertoast.showToast(msg: 'Saved to Gallery successfully!');
      } else {
        await Fluttertoast.showToast(msg: 'Failed to save to Gallery.');
      }
    } catch (e) {
      debugPrint('Error saving to gallery: $e');
      await Fluttertoast.showToast(msg: 'Error saving to gallery: $e');
    }
  }

  Future<void> _copyToDownloads() async {
    try {
      await DownloadFolder.copyToPublic(_localPath!, widget.name);
      await Fluttertoast.showToast(
        msg: 'Copied to ${DownloadFolder.displayName}',
      );
    } catch (e) {
      debugPrint('Error copying to downloads: $e');
      await Fluttertoast.showToast(msg: 'Could not copy the file.');
    }
  }

  bool _isVideoFile(String filename) {
    final nameLower = filename.toLowerCase();
    return nameLower.endsWith('.mp4') ||
        nameLower.endsWith('.mov') ||
        nameLower.endsWith('.mkv') ||
        nameLower.endsWith('.avi') ||
        nameLower.endsWith('.webm') ||
        nameLower.endsWith('.3gp') ||
        nameLower.endsWith('.m4v');
  }

  bool _isGifFile(String filename) => filename.toLowerCase().endsWith('.gif');

  Widget _buildInlineGif(BuildContext context) {
    final path = _localPath!;
    final textColor = widget.foregroundColor;
    final subTextColor = textColor.withValues(alpha: 0.75);
    final cardBgColor = widget.foregroundColor.withValues(alpha: 0.1);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: cardBgColor,
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: _openFile,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: 160,
                maxWidth: 360,
                maxHeight: 360,
              ),
              child: Image.file(
                File(path),
                key: ValueKey('${widget.hash}:$path'),
                fit: BoxFit.contain,
                gaplessPlayback: true,
                errorBuilder: (context, error, stackTrace) {
                  debugPrint('Error displaying GIF ${widget.name}: $error');
                  return const SizedBox(
                    width: 160,
                    height: 120,
                    child: Center(child: Icon(Icons.broken_image, size: 36)),
                  );
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: textColor,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${_friendlyUnit(widget.size)} • GIF',
                        style: TextStyle(color: subTextColor, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.photo_library_outlined, size: 20),
                  color: textColor,
                  tooltip: 'Save to Gallery',
                  onPressed: _saveToGallery,
                  constraints: const BoxConstraints(),
                  padding: const EdgeInsets.all(4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isCompleted && _localPath != null && _isGifFile(widget.name)) {
      return _buildInlineGif(context);
    }

    if (_isCompleted && _localPath != null && _isVideoFile(widget.name)) {
      return InChatVideoPlayerWidget(
        videoPath: _localPath!,
        filename: widget.name,
        fileSize: widget.size,
        foregroundColor: widget.foregroundColor,
        onSaveToGallery: _saveToGallery,
        onOpenFile: _openFile,
      );
    }

    final theme = Theme.of(context);

    final cardBgColor = widget.foregroundColor.withValues(alpha: 0.1);

    final textColor = widget.foregroundColor;
    final subTextColor = textColor.withValues(alpha: 0.75);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardBgColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildActionButton(theme),
          const SizedBox(width: 12),
          Flexible(
            child: GestureDetector(
              onTap: _isCompleted ? _openFile : null,
              behavior: HitTestBehavior.opaque,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.name,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: textColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _getStatusSubtext(),
                    style: TextStyle(
                      fontSize: 11,
                      color: subTextColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_isCompleted) ...[
            if (_isMediaFile(widget.name)) ...[
              const SizedBox(width: 12),
              IconButton(
                icon: const Icon(Icons.photo_library_outlined, size: 20),
                color: textColor,
                tooltip: 'Save to Gallery',
                onPressed: _saveToGallery,
                constraints: const BoxConstraints(),
                padding: EdgeInsets.zero,
              ),
            ] else if (DownloadFolder.isPrivate(_localPath ?? '')) ...[
              const SizedBox(width: 12),
              IconButton(
                icon: const Icon(Icons.save_alt_rounded, size: 20),
                color: textColor,
                tooltip: 'Copy to ${DownloadFolder.displayName}',
                onPressed: _copyToDownloads,
                constraints: const BoxConstraints(),
                padding: EdgeInsets.zero,
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildActionButton(ThemeData theme) {
    if (_isChecking) {
      return SizedBox(
        width: 36,
        height: 36,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: widget.foregroundColor,
        ),
      );
    }

    if (_isCompleted) {
      return GestureDetector(
        onTap: _openFile,
        child: CircleAvatar(
          radius: 18,
          backgroundColor: Colors.white,
          child: Icon(
            Icons.insert_drive_file_rounded,
            color: theme.colorScheme.primary,
            size: 20,
          ),
        ),
      );
    }

    if (_isDownloading) {
      return GestureDetector(
        onTap: _cancelDownload,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 36,
              height: 36,
              child: CircularProgressIndicator(
                value: _progress > 0 ? _progress : null,
                strokeWidth: 2.5,
                valueColor:
                    AlwaysStoppedAnimation<Color>(widget.foregroundColor),
                backgroundColor: widget.foregroundColor.withValues(alpha: 0.2),
              ),
            ),
            const Icon(
              Icons.close_rounded,
              color: Colors.red,
              size: 18,
            ),
          ],
        ),
      );
    }

    return GestureDetector(
      onTap: _startDownload,
      child: CircleAvatar(
        radius: 18,
        backgroundColor: Colors.white,
        child: Icon(
          Icons.file_download_rounded,
          color: theme.colorScheme.primary,
          size: 20,
        ),
      ),
    );
  }

  String _getStatusSubtext() {
    final sizeFriendly = _friendlyUnit(widget.size);
    if (_statusText.isNotEmpty) {
      return '$sizeFriendly • $_statusText';
    }
    return sizeFriendly;
  }

  String _friendlyUnit(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024)
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
}

class InChatVideoPlayerWidget extends StatefulWidget {
  const InChatVideoPlayerWidget({
    super.key,
    required this.videoPath,
    required this.filename,
    required this.fileSize,
    required this.foregroundColor,
    required this.onSaveToGallery,
    required this.onOpenFile,
  });

  final String videoPath;
  final String filename;
  final int fileSize;
  final Color foregroundColor;
  final VoidCallback onSaveToGallery;
  final VoidCallback onOpenFile;

  @override
  State<InChatVideoPlayerWidget> createState() =>
      _InChatVideoPlayerWidgetState();
}

class _InChatVideoPlayerWidgetState extends State<InChatVideoPlayerWidget> {
  late VideoPlayerController _controller;
  bool _isInitialized = false;
  bool _hasError = false;
  bool _showControls = true;
  bool _isMuted = false;
  Timer? _hideControlsTimer;

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  Future<void> _initPlayer() async {
    try {
      final file = File(widget.videoPath);
      if (!file.existsSync()) {
        if (mounted) setState(() => _hasError = true);
        return;
      }
      _controller = VideoPlayerController.file(file);
      await _controller.initialize();
      _controller.addListener(_videoListener);
      if (mounted) {
        setState(() {
          _isInitialized = true;
        });
      }
    } catch (e) {
      debugPrint('Error initializing video player: $e');
      if (mounted) {
        setState(() => _hasError = true);
      }
    }
  }

  void _videoListener() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    if (_isInitialized) {
      _controller.removeListener(_videoListener);
      _controller.dispose();
    }
    super.dispose();
  }

  void _togglePlay() {
    if (!_isInitialized) return;
    setState(() {
      if (_controller.value.isPlaying) {
        _controller.pause();
        _showControls = true;
      } else {
        _controller.play();
        _startHideControlsTimer();
      }
    });
  }

  void _toggleMute() {
    if (!_isInitialized) return;
    setState(() {
      _isMuted = !_isMuted;
      _controller.setVolume(_isMuted ? 0.0 : 1.0);
    });
  }

  void _startHideControlsTimer() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _controller.value.isPlaying) {
        setState(() {
          _showControls = false;
        });
      }
    });
  }

  void _onTapVideo() {
    setState(() {
      _showControls = !_showControls;
    });
    if (_showControls && _controller.value.isPlaying) {
      _startHideControlsTimer();
    }
  }

  void _openFullScreen() {
    _controller.pause();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => FullScreenVideoViewer(
          videoPath: widget.videoPath,
          filename: widget.filename,
        ),
      ),
    );
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (duration.inHours > 0) {
      return '${duration.inHours}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  String _friendlyUnit(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024)
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  @override
  Widget build(BuildContext context) {

    final cardBgColor = widget.foregroundColor.withValues(alpha: 0.1);

    final textColor = widget.foregroundColor;
    final subTextColor = textColor.withValues(alpha: 0.75);

    if (_hasError) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cardBgColor,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            const Icon(Icons.movie_creation_outlined,
                color: Colors.red, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.filename,
                    style: TextStyle(
                        fontWeight: FontWeight.bold, color: textColor),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text('Video downloaded (${_friendlyUnit(widget.fileSize)})',
                      style: TextStyle(fontSize: 11, color: subTextColor)),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.open_in_new, size: 20),
              color: textColor,
              onPressed: widget.onOpenFile,
              tooltip: 'Open Video Externally',
            ),
            IconButton(
              icon: const Icon(Icons.photo_library_outlined, size: 20),
              color: textColor,
              onPressed: widget.onSaveToGallery,
              tooltip: 'Save to Gallery',
            ),
          ],
        ),
      );
    }

    final rawAspectRatio =
        _isInitialized ? _controller.value.aspectRatio : 16 / 9;
    final clampedAspectRatio = rawAspectRatio.clamp(0.75, 1.78);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: cardBgColor,
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header info & actions
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
            child: Row(
              children: [
                const Icon(Icons.videocam_rounded, color: Colors.red, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.filename,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: textColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  color: textColor,
                  tooltip: 'Save to Gallery',
                  onPressed: widget.onSaveToGallery,
                  constraints: const BoxConstraints(),
                  padding: const EdgeInsets.all(4),
                ),
                IconButton(
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  color: textColor,
                  tooltip: 'Open in external app',
                  onPressed: widget.onOpenFile,
                  constraints: const BoxConstraints(),
                  padding: const EdgeInsets.all(4),
                ),
              ],
            ),
          ),
          // Video Player Container
          GestureDetector(
            onTap: _onTapVideo,
            child: Stack(
              alignment: Alignment.center,
              children: [
                AspectRatio(
                  aspectRatio: clampedAspectRatio,
                  child: _isInitialized
                      ? VideoPlayer(_controller)
                      : const ColoredBox(
                          color: Colors.black26,
                          child: Center(
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          ),
                        ),
                ),
                // Play / Pause Overlay Center Icon
                if (_isInitialized &&
                    (_showControls || !_controller.value.isPlaying))
                  AnimatedOpacity(
                    opacity: _showControls || !_controller.value.isPlaying
                        ? 1.0
                        : 0.0,
                    duration: const Duration(milliseconds: 200),
                    child: CircleAvatar(
                      radius: 28,
                      backgroundColor: Colors.black54,
                      child: IconButton(
                        iconSize: 32,
                        icon: Icon(
                          _controller.value.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: Colors.white,
                        ),
                        onPressed: _togglePlay,
                      ),
                    ),
                  ),
                // Bottom control overlay bar (Progress slider, time, mute, fullscreen)
                if (_isInitialized)
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: AnimatedOpacity(
                      opacity: _showControls || !_controller.value.isPlaying
                          ? 1.0
                          : 0.0,
                      duration: const Duration(milliseconds: 200),
                      child: Container(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Colors.transparent, Colors.black87],
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SliderTheme(
                              data: const SliderThemeData(
                                trackHeight: 3,
                                thumbShape: RoundSliderThumbShape(
                                    enabledThumbRadius: 6),
                                overlayShape:
                                    RoundSliderOverlayShape(overlayRadius: 10),
                                activeTrackColor: Colors.redAccent,
                                inactiveTrackColor: Colors.white30,
                                thumbColor: Colors.redAccent,
                              ),
                              child: Slider(
                                value: _controller.value.position.inMilliseconds
                                    .toDouble()
                                    .clamp(
                                      0.0,
                                      _controller.value.duration.inMilliseconds
                                          .toDouble(),
                                    ),
                                max: _controller.value.duration.inMilliseconds
                                    .toDouble(),
                                onChanged: (value) {
                                  _controller.seekTo(
                                      Duration(milliseconds: value.toInt()));
                                },
                              ),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '${_formatDuration(_controller.value.position)} / ${_formatDuration(_controller.value.duration)}',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: Icon(
                                        _isMuted
                                            ? Icons.volume_off_rounded
                                            : Icons.volume_up_rounded,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                      onPressed: _toggleMute,
                                      constraints: const BoxConstraints(),
                                      padding: const EdgeInsets.all(4),
                                    ),
                                    const SizedBox(width: 8),
                                    IconButton(
                                      icon: const Icon(Icons.fullscreen_rounded,
                                          color: Colors.white, size: 20),
                                      onPressed: _openFullScreen,
                                      constraints: const BoxConstraints(),
                                      padding: const EdgeInsets.all(4),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class FullScreenVideoViewer extends StatefulWidget {
  const FullScreenVideoViewer({
    super.key,
    required this.videoPath,
    required this.filename,
  });

  final String videoPath;
  final String filename;

  @override
  State<FullScreenVideoViewer> createState() => _FullScreenVideoViewerState();
}

class _FullScreenVideoViewerState extends State<FullScreenVideoViewer> {
  late VideoPlayerController _controller;
  bool _isInitialized = false;
  bool _showControls = true;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _initController();
  }

  Future<void> _initController() async {
    _controller = VideoPlayerController.file(File(widget.videoPath));
    await _controller.initialize();
    _controller.addListener(() => setState(() {}));
    await _controller.play();
    if (mounted) {
      setState(() => _isInitialized = true);
      _startHideTimer();
    }
  }

  void _startHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _controller.value.isPlaying) {
        setState(() => _showControls = false);
      }
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _togglePlay() {
    if (!_isInitialized) return;
    setState(() {
      if (_controller.value.isPlaying) {
        _controller.pause();
        _showControls = true;
      } else {
        _controller.play();
        _startHideTimer();
      }
    });
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (duration.inHours > 0) {
      return '${duration.inHours}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          alignment: Alignment.center,
          children: [
            GestureDetector(
              onTap: () {
                setState(() => _showControls = !_showControls);
                if (_showControls && _controller.value.isPlaying) {
                  _startHideTimer();
                }
              },
              child: Center(
                child: _isInitialized
                    ? AspectRatio(
                        aspectRatio: _controller.value.aspectRatio,
                        child: VideoPlayer(_controller),
                      )
                    : const CircularProgressIndicator(color: Colors.white),
              ),
            ),
            // Header Bar
            if (_showControls)
              Positioned(
                top: 10,
                left: 10,
                right: 10,
                child: Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: Colors.black54,
                      child: IconButton(
                        icon: const Icon(Icons.arrow_back, color: Colors.white),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.filename,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            // Center Play/Pause button
            if (_isInitialized && _showControls)
              CircleAvatar(
                radius: 32,
                backgroundColor: Colors.black54,
                child: IconButton(
                  iconSize: 40,
                  icon: Icon(
                    _controller.value.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    color: Colors.white,
                  ),
                  onPressed: _togglePlay,
                ),
              ),
            // Bottom Seek Bar Controls
            if (_isInitialized && _showControls)
              Positioned(
                bottom: 20,
                left: 20,
                right: 20,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Slider(
                      value: _controller.value.position.inMilliseconds
                          .toDouble()
                          .clamp(
                            0.0,
                            _controller.value.duration.inMilliseconds
                                .toDouble(),
                          ),
                      max: _controller.value.duration.inMilliseconds.toDouble(),
                      activeColor: Colors.redAccent,
                      inactiveColor: Colors.white30,
                      onChanged: (val) {
                        _controller.seekTo(Duration(milliseconds: val.toInt()));
                      },
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _formatDuration(_controller.value.position),
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12),
                        ),
                        Text(
                          _formatDuration(_controller.value.duration),
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
