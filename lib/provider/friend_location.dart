import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:retroshare/common/friend_list_xml.dart';
import 'package:retroshare/model/http_exception.dart';
import 'package:retroshare_api_wrapper/retroshare.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FriendLocations with ChangeNotifier {
  static const _pendingFriendNamesKey = 'pending_short_invite_friend_names';
  List<Location> _friendlist = [];
  final Map<String, String> _pendingFriendNames = {};
  bool _pendingFriendNamesLoaded = false;
  List<Location> get friendlist => _friendlist;
  late AuthToken _authToken;

  set authToken(AuthToken authToken) {
    _authToken = authToken;
    notifyListeners();
  }

  AuthToken get authToken => _authToken;

  Future<void> _loadPendingFriendNames() async {
    if (_pendingFriendNamesLoaded) return;
    _pendingFriendNamesLoaded = true;
    final encoded =
        (await SharedPreferences.getInstance()).getString(_pendingFriendNamesKey);
    if (encoded == null) return;
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is Map) {
        _pendingFriendNames.addAll(
          decoded.map(
            (key, value) => MapEntry(key.toString(), value.toString()),
          ),
        );
      }
    } catch (e) {
      debugPrint('Error loading pending short-invite names: $e');
    }
  }

  Future<void> _savePendingFriendNames() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _pendingFriendNamesKey,
      jsonEncode(_pendingFriendNames),
    );
  }

  Future<void> fetchfriendLocation() async {
    try {
      await _loadPendingFriendNames();
      // Give the native engine a moment to finish disk writes if a friend was just added
      await Future.delayed(const Duration(milliseconds: 500));
      
      final sslIds = await RsPeers.getFriendList(_authToken);
      debugPrint('Fetched ${sslIds.length} friend IDs');
      
      final locations = <Location>[];
      for (var i = 0; i < sslIds.length; i++) {
        try {
          var details = await RsPeers.getPeerFriendDetails(sslIds[i], _authToken);
          try {
            final statusMessage =
                await RsChats.getCustomStateString(sslIds[i], _authToken);
            details = details.copyWith(statusMessage: statusMessage);
          } catch (e) {
            debugPrint(
                'Error fetching status message for friend ${sslIds[i]}: $e',);
          }
          final accountName = details.accountName.trim();
          final pendingName = _pendingFriendNames[sslIds[i]];
          if (accountName.isEmpty && pendingName?.isNotEmpty == true) {
            details = details.copyWith(
              accountName: pendingName ?? '',
              statusMessage: 'Validation pending',
            );
          } else if (accountName.isNotEmpty && pendingName != null) {
            _pendingFriendNames.remove(sslIds[i]);
            await _savePendingFriendNames();
          }
          locations.add(details);
        } catch (e) {
          debugPrint('Error fetching details for friend ${sslIds[i]}: $e');
        }
      }

      // Fetch actual peer statuses (online/away/busy/idle/inactive)
       final statusMap = await RsStatus.getStatusList(_authToken);
       debugPrint('Fetched ${statusMap.length} peer statuses: $statusMap');

      // Merge status into locations
       final locationsWithStatus = <Location>[];
       for (final loc in locations) {
         final peerStatus = statusMap[loc.rsPeerId];
         if (peerStatus != null) {
           locationsWithStatus.add(loc.copyWith(status: peerStatus));
         } else {
           // If no status info, set online (3) if connected, offline (0) if not
           locationsWithStatus.add(
             loc.copyWith(status: loc.isOnline ? 3 : 0),
           );
         }
       }

      _friendlist = locationsWithStatus;
      notifyListeners();
    } catch (e) {
      debugPrint('Error in fetchfriendLocation: $e');
    }
  }

  Future<void> addFriendLocation(String base64Payload) async {
    var isAdded = false;
    var isShortInvite = false;
    String? shortInvitePeerId;
    String? shortInviteName;
    final friendsBefore = (await RsPeers.getFriendList(_authToken)).toSet();
    try {
      var inviteText = base64Payload.trim();
      if (inviteText.contains('%')) {
        try {
          inviteText = Uri.decodeComponent(inviteText);
          debugPrint('Decoded URL-encoded invite: $inviteText');
        } catch (e) {
          debugPrint('Error decoding URL-encoded invite: $e');
        }
      }
      try {
        final shortDetails =
            await RsPeers.parseShortInvite(_authToken, inviteText);
        isShortInvite = true;
        shortInvitePeerId = shortDetails['id'] as String?;
        shortInviteName = shortDetails['name'] as String?;
      } catch (_) {
        isShortInvite = false;
      }

      if (isShortInvite) {
        debugPrint(
          'Adding parsed short invite for peer $shortInvitePeerId',
        );
        isAdded = await RsPeers.acceptShortInvite(_authToken, inviteText);
      } else {
        debugPrint('Adding long invite, length: ${inviteText.length}');
        isAdded = await RsPeers.acceptInvite(
          _authToken,
          inviteText,
        );
      }
    } catch (e) {
      debugPrint('Error in addFriendLocation native call: $e');
      throw HttpException('Failed to add friend: $e');
    }

    if (!isAdded) {
      // Some RetroShare core versions return false after accepting and saving
      // a valid certificate. Verify the authoritative friend list before
      // reporting an error to the user.
      await Future.delayed(const Duration(milliseconds: 500));
      final friendsAfter = (await RsPeers.getFriendList(_authToken)).toSet();
      final newlyAdded = friendsAfter.difference(friendsBefore);
      final shortPeerWasAdded = shortInvitePeerId != null &&
          !friendsBefore.contains(shortInvitePeerId) &&
          friendsAfter.contains(shortInvitePeerId);
      if (newlyAdded.isNotEmpty || shortPeerWasAdded) {
        debugPrint(
          'Friend API returned false, but core added peers: $newlyAdded',
        );
        isAdded = true;
      } else {
        debugPrint(
          'Friend addition returned false; no new peer appeared in friend list',
        );
        throw HttpException('Invalid invite or friend is already added');
      }
    }

    if (isShortInvite &&
        shortInvitePeerId != null &&
        shortInviteName?.trim().isNotEmpty == true) {
      await _loadPendingFriendNames();
      _pendingFriendNames[shortInvitePeerId] = shortInviteName!.trim();
      await _savePendingFriendNames();
    }
    
    try {
      await RsIdentity.setAutoAddFriendIdsAsContact(true, _authToken);
    } catch (e) {
      debugPrint('Error setting auto-add contact: $e');
    }

    // Refresh the list multiple times as the core might take a few seconds to update
    await fetchfriendLocation();
    Future.delayed(const Duration(seconds: 2), fetchfriendLocation);
    Future.delayed(const Duration(seconds: 5), fetchfriendLocation);
  }

  static bool _isSuccess(Map<String, dynamic> response) {
    final retval = response['retval'];
    return retval == true || retval == 1;
  }

  /// Imports a friend list exported by RetroShare desktop, the same way as
  /// NewFriendList::importFriendlist() does there.
  ///
  /// [onProgress] gets the number of locations handled so far.
  Future<FriendListImportResult> importFriendList(
    FriendListFile file, {
    void Function(int done)? onProgress,
  }) async {
    final result = FriendListImportResult();
    final friendsBefore = (await RsPeers.getFriendList(_authToken)).toSet();
    String? ownSslId;
    try {
      ownSslId = await RsAccounts.getCurrentAccountId(_authToken);
    } catch (e) {
      debugPrint('Error fetching own node id: $e');
    }

    final accepted = <String, String>{};
    var done = 0;
    for (final profile in file.profiles) {
      for (final location in profile.locations) {
        final label = location.location.isEmpty
            ? profile.name
            : '${profile.name} (${location.location})';
        // The file also lists this node if it was a friend of the exporter.
        if (location.sslId.isEmpty || location.sslId != ownSslId) {
          var isAccepted = false;
          try {
            isAccepted = _isSuccess(
              await rsApiCall(
                '/rsPeers/acceptInvite',
                authToken: _authToken,
                params: {
                  'invite': location.certificate,
                  'flags': location.servicePermFlags,
                },
              ),
            );
          } catch (e) {
            debugPrint('Error importing friend ${location.sslId}: $e');
          }
          if (!isAccepted) {
            result.failed.add(label);
          } else if (friendsBefore.contains(location.sslId)) {
            result.alreadyFriends++;
          } else if (location.sslId.isEmpty) {
            result.added++;
          } else {
            accepted[location.sslId] = label;
          }
        }
        onProgress?.call(++done);
      }
    }

    // acceptInvite also returns true when the core refused to add the node,
    // so check what is really in the friend list now.
    if (accepted.isNotEmpty) {
      final friendsAfter = (await RsPeers.getFriendList(_authToken)).toSet();
      accepted.forEach((sslId, label) {
        if (friendsAfter.contains(sslId)) {
          result.added++;
        } else {
          result.failed.add(label);
        }
      });
    }

    await _importGroups(file.groups, result);

    if (result.added > 0) {
      try {
        await RsIdentity.setAutoAddFriendIdsAsContact(true, _authToken);
      } catch (e) {
        debugPrint('Error setting auto-add contact: $e');
      }
    }

    await fetchfriendLocation();
    return result;
  }

  /// Groups are matched by name because their ids differ between nodes.
  Future<void> _importGroups(
    List<FriendListGroup> groups,
    FriendListImportResult result,
  ) async {
    if (groups.isEmpty) return;

    Future<Map<String, String>> groupIdsByName() async => {
          for (final group in await RsPeers.getGroupInfoList(_authToken))
            group['name'].toString(): group['id'].toString(),
        };

    var groupIds = <String, String>{};
    try {
      groupIds = await groupIdsByName();
    } catch (e) {
      debugPrint('Error fetching groups: $e');
      result.failedGroups.addAll(groups.map((group) => group.name));
      return;
    }

    for (final group in groups) {
      try {
        if (!groupIds.containsKey(group.name)) {
          await rsApiCall(
            '/rsPeers/addGroup',
            authToken: _authToken,
            params: {
              'groupInfo': {'name': group.name, 'flag': group.flag},
            },
          );
          groupIds = await groupIdsByName();
        }
        final groupId = groupIds[group.name];
        final pgpIds = group.pgpIds.where((id) => id.isNotEmpty).toList();
        if (groupId == null) {
          result.failedGroups.add(group.name);
        } else if (pgpIds.isNotEmpty) {
          final response = await rsApiCall(
            '/rsPeers/assignPeersToGroup',
            authToken: _authToken,
            params: {'groupId': groupId, 'peerIds': pgpIds, 'assign': true},
          );
          if (!_isSuccess(response)) result.failedGroups.add(group.name);
        }
      } catch (e) {
        debugPrint('Error importing group ${group.name}: $e');
        result.failedGroups.add(group.name);
      }
    }
  }
}
