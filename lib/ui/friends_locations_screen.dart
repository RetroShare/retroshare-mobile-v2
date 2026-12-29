import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:retroshare/common/empty_state_image.dart';
import 'package:retroshare/common/friend_list_xml.dart';
import 'package:retroshare/common/person_delegate.dart';
import 'package:retroshare/common/shimmer.dart';
import 'package:retroshare/provider/friend_location.dart';
import 'package:retroshare_api_wrapper/retroshare.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum LocationSortOption { name, status, hideOffline, importFriendList }

class FriendsLocationsScreen extends StatefulWidget {
  const FriendsLocationsScreen({super.key});

  @override
  FriendsLocationsScreenState createState() => FriendsLocationsScreenState();
}

class FriendsLocationsScreenState extends State<FriendsLocationsScreen> {
  LocationSortOption _sortOption = LocationSortOption.status;
  static const _hideOfflineKey = 'friend_locations_hide_offline';
  bool _hideOffline = false;
  late final Future<void> _hideOfflineLoaded = _loadHideOffline();

  @override
  void initState() {
    super.initState();
    if (mounted) _getFriendsAccounts();
  }

  Future<void> _getFriendsAccounts() async {
    final provider = Provider.of<FriendLocations>(context, listen: false);
    // The list is only shown once this future is done, so the saved choice
    // is applied before any offline friend can appear.
    await _hideOfflineLoaded;
    await provider.fetchfriendLocation();
  }

  Future<void> _loadHideOffline() async {
    final prefs = await SharedPreferences.getInstance();
    _hideOffline = prefs.getBool(_hideOfflineKey) ?? false;
  }

  Future<void> _saveHideOffline(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hideOfflineKey, value);
  }

  Future<void> _importFriendList() async {
    final provider = Provider.of<FriendLocations>(context, listen: false);
    final FriendListFile file;
    try {
      final picked = await FilePicker.pickFile(
        // Android greys out .xml files that another app saved with a
        // different MIME type, so only filter on desktop.
        type: Platform.isAndroid ? FileType.any : FileType.custom,
        allowedExtensions: Platform.isAndroid ? null : ['xml'],
      );
      if (picked == null) return;
      file = FriendListFile.parse(await picked.readAsBytes());
    } on FormatException catch (e) {
      await _showMessage('Import failed', e.message);
      return;
    } catch (e) {
      debugPrint('Error reading friend list: $e');
      await _showMessage('Import failed', 'The file could not be read.');
      return;
    }
    if (!mounted) return;

    if (file.locationCount == 0) {
      await _showMessage(
        'Nothing to import',
        'The file contains no friend locations.',
      );
      return;
    }
    if (!await _confirmImport(file) || !mounted) return;

    final navigator = Navigator.of(context, rootNavigator: true);
    final progress = ValueNotifier<int>(0);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: const Text('Importing friends'),
            content: ValueListenableBuilder<int>(
              valueListenable: progress,
              builder: (_, done, __) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LinearProgressIndicator(value: done / file.locationCount),
                  const SizedBox(height: 12),
                  Text('$done of ${file.locationCount} locations'),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    FriendListImportResult? result;
    try {
      result = await provider.importFriendList(
        file,
        onProgress: (done) => progress.value = done,
      );
    } catch (e) {
      debugPrint('Error importing friend list: $e');
    }
    navigator.pop();

    if (result == null) {
      await _showMessage(
        'Import failed',
        'RetroShare could not be reached. Please try again.',
      );
      return;
    }
    await _showMessage(
      result.hasErrors ? 'Import finished with errors' : 'Import finished',
      [
        'Added: ${result.added}',
        if (result.alreadyFriends > 0)
          'Already in your list: ${result.alreadyFriends}',
        if (result.failed.isNotEmpty)
          'Not added:\n${result.failed.join('\n')}',
        if (result.failedGroups.isNotEmpty)
          'Groups not imported:\n${result.failedGroups.join('\n')}',
      ].join('\n\n'),
    );
  }

  Future<bool> _confirmImport(FriendListFile file) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Import friend list?'),
        content: Text(
          'Friends: ${file.profiles.length}\n'
          'Locations: ${file.locationCount}\n\n'
          'They will be added as trusted friends. '
          'Only import a file you exported yourself.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Import'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _showMessage(String title, String message) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(message)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  List<Location> _sortedLocations(List<Location> locations) {
    final sorted = locations
        .where((location) => !_hideOffline || location.isOnline)
        .toList();
    if (_sortOption == LocationSortOption.name) {
      sorted.sort((a, b) => a.accountName
          .toLowerCase()
          .compareTo(b.accountName.toLowerCase()),);
    } else if (_sortOption == LocationSortOption.status) {
      sorted.sort((a, b) {
        // Online first, then away, busy, inactive, offline last
        int getWeight(Location loc) {
          if (loc.isOnline) {
            switch (loc.status) {
              case 3:
                return 0; // Online
              case 1:
                return 1; // Away
              case 2:
                return 2; // Busy
              case 4:
                return 3; // Inactive
              default:
                return 0; // Connected but unknown status → treat as online
            }
          }
          return 4; // Offline
        }

        final weightA = getWeight(a);
        final weightB = getWeight(b);
        if (weightA != weightB) return weightA.compareTo(weightB);
        return a.accountName
            .toLowerCase()
            .compareTo(b.accountName.toLowerCase());
      });
    }
    return sorted;
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.surface,
        shadowColor: Colors.transparent,
        title: Text(
          'Friend Location',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurface,
            fontSize: 14.5,
          ),
        ),
        leading: BackButton(
          color: Theme.of(context).colorScheme.onSurface,
          onPressed: () {
            Navigator.of(context).pop();
          },
        ),
        actions: [
          PopupMenuButton<LocationSortOption>(
            icon: Icon(
              Icons.more_vert,
              color: Theme.of(context).colorScheme.onSurface,
            ),
            onSelected: (LocationSortOption result) {
              if (result == LocationSortOption.importFriendList) {
                _importFriendList();
                return;
              }
              setState(() {
                if (result == LocationSortOption.hideOffline) {
                  _hideOffline = !_hideOffline;
                  _saveHideOffline(_hideOffline);
                } else {
                  _sortOption = result;
                }
              });
            },
            itemBuilder: (BuildContext context) =>
                <PopupMenuEntry<LocationSortOption>>[
              PopupMenuItem<LocationSortOption>(
                value: LocationSortOption.name,
                child: Row(
                  children: [
                    Icon(
                      Icons.sort_by_alpha,
                      size: 20,
                      color: _sortOption == LocationSortOption.name
                          ? Theme.of(context).colorScheme.primary
                          : null,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Sort by name',
                      style: TextStyle(
                        fontWeight: _sortOption == LocationSortOption.name
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuItem<LocationSortOption>(
                value: LocationSortOption.status,
                child: Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 20,
                      color: _sortOption == LocationSortOption.status
                          ? Theme.of(context).colorScheme.primary
                          : null,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Sort by status',
                      style: TextStyle(
                        fontWeight: _sortOption == LocationSortOption.status
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                    ),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              CheckedPopupMenuItem<LocationSortOption>(
                value: LocationSortOption.hideOffline,
                checked: _hideOffline,
                child: const Text('Hide offline'),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem<LocationSortOption>(
                value: LocationSortOption.importFriendList,
                child: Row(
                  children: [
                    Icon(Icons.file_open_outlined, size: 20),
                    SizedBox(width: 12),
                    Flexible(child: Text('Import friend list')),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: FutureBuilder(
          future: _getFriendsAccounts(),
          builder: (context, snapshot) {
            return snapshot.connectionState == ConnectionState.done
                ? Consumer<FriendLocations>(
                    builder: (ctx, idsTuple, _) {
                      if (idsTuple.friendlist.isEmpty) {
                        return Center(
                          child: SingleChildScrollView(
                            child: SizedBox(
                              width: 250,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: <Widget>[
                                  const EmptyStateImage(EmptyState.noFriendNodes),
                                  const SizedBox(height: 20),
                                  Text(
                                    'No friend locations yet',
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                    textAlign: TextAlign.center,
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 5,
                                    ),
                                    child: Text(
                                      'You can add friends in the menu',
                                      style:
                                          Theme.of(context).textTheme.bodyLarge,
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                  TextButton.icon(
                                    onPressed: _importFriendList,
                                    icon: const Icon(Icons.file_open_outlined),
                                    label: const Text('Import friend list'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }

                      final sorted =
                          _sortedLocations(idsTuple.friendlist);

                      return ListView.builder(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        itemCount: sorted.length,
                        itemBuilder: (BuildContext context, int index) {
                          return Card(
                            elevation: 2,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: PersonDelegate(
                              data: PersonDelegateData.locationData(
                                sorted[index],
                              ),
                              onPressed: () {
                                Navigator.pushNamed(
                                  context,
                                  '/friend_location_detail',
                                  arguments: {
                                    'location': sorted[index],
                                  },
                                );
                              },
                            ),
                          );
                        },
                      );
                    },
                  )
                : friendLocationShimmer();
          },
        ),
      ),
    );
  }
}
