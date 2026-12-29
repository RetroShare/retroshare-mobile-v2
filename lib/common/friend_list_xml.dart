import 'dart:convert';

import 'package:xml/xml.dart';

/// One friend node (location) stored in a RetroShare friend list file.
class FriendListLocation {
  const FriendListLocation({
    required this.sslId,
    required this.location,
    required this.certificate,
    required this.servicePermFlags,
  });

  /// Only informative in the file, the certificate is what gets imported.
  final String sslId;
  final String location;
  final String certificate;
  final int servicePermFlags;
}

/// A friend (PGP profile) with all of its locations.
class FriendListProfile {
  const FriendListProfile({
    required this.pgpId,
    required this.name,
    required this.locations,
  });

  final String pgpId;
  final String name;
  final List<FriendListLocation> locations;
}

class FriendListGroup {
  const FriendListGroup({
    required this.name,
    required this.flag,
    required this.pgpIds,
  });

  final String name;
  final int flag;
  final List<String> pgpIds;
}

/// Content of the XML file written by "Export friendlist" in RetroShare
/// desktop (NewFriendList::exportFriendlist).
class FriendListFile {
  const FriendListFile({required this.profiles, required this.groups});

  /// Throws a [FormatException] if [bytes] is not a RetroShare friend list.
  factory FriendListFile.parse(List<int> bytes) {
    final XmlDocument document;
    try {
      var text = utf8.decode(bytes);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      document = XmlDocument.parse(text);
    } on FormatException {
      // XmlException is a FormatException too.
      throw const FormatException('The file is not a valid XML file.');
    }

    final root = document.rootElement;
    final pgpIds = root.getElement('pgpIDs');
    if (root.name.local != 'root' || pgpIds == null) {
      throw const FormatException(
        'The file is not a RetroShare friend list.',
      );
    }

    return FriendListFile(
      profiles: [
        for (final pgp in pgpIds.findElements('pgpID'))
          FriendListProfile(
            pgpId: pgp.getAttribute('id') ?? '',
            name: pgp.getAttribute('name') ?? '',
            locations: [
              for (final ssl in pgp.findElements('sslID'))
                FriendListLocation(
                  sslId: ssl.getAttribute('sslID') ?? '',
                  location: ssl.getAttribute('location') ?? '',
                  certificate: ssl.getAttribute('certificate')?.trim() ?? '',
                  servicePermFlags: _intAttribute(ssl, 'service_perm_flags'),
                ),
            ],
          ),
      ],
      groups: [
        for (final group
            in root.getElement('groups')?.findElements('group') ??
                const <XmlElement>[])
          FriendListGroup(
            name: group.getAttribute('name') ?? '',
            flag: _intAttribute(group, 'flag'),
            pgpIds: [
              for (final pgp in group.findElements('pgpID'))
                pgp.getAttribute('id') ?? '',
            ],
          ),
      ],
    );
  }

  final List<FriendListProfile> profiles;
  final List<FriendListGroup> groups;

  int get locationCount =>
      profiles.fold(0, (sum, profile) => sum + profile.locations.length);

  static int _intAttribute(XmlElement element, String name) =>
      int.tryParse(element.getAttribute(name) ?? '') ?? 0;
}

/// What happened while importing a [FriendListFile].
class FriendListImportResult {
  int added = 0;
  int alreadyFriends = 0;

  /// Names of the locations the RetroShare core did not accept.
  final List<String> failed = [];

  /// Names of the groups that could not be created or filled.
  final List<String> failedGroups = [];

  bool get hasErrors => failed.isNotEmpty || failedGroups.isNotEmpty;
}
