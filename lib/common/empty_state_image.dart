import 'package:flutter/material.dart';

/// The pictures shown on screens that have nothing to list yet.
enum EmptyState {
  noChats('no_chats'),
  noContacts('no_contacts'),
  noMessages('no_messages'),
  noParticipants('no_participants'),
  noFriendNodes('no_friend_nodes'),
  noPublicChats('no_public_chats'),
  noNotifications('no_notifications'),
  noChatResults('no_chat_results'),
  noPeopleResults('no_people_results');

  const EmptyState(this.fileName);

  final String fileName;
}

/// Shows an [EmptyState] picture in its light or dark version, following the
/// app theme.
///
/// The PNG files are made from the SVG files in assets/empty_state/source.
class EmptyStateImage extends StatelessWidget {
  const EmptyStateImage(this.state, {super.key});

  final EmptyState state;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final variant = isDark ? 'dark' : 'light';

    return Image.asset(
      'assets/empty_state/${state.fileName}_$variant.png',
      excludeFromSemantics: true,
    );
  }
}
