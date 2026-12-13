import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:img_syncer/sync_timer.dart';
import 'package:img_syncer/global.dart';
import 'package:img_syncer/notifications/local_notifier.dart';
import 'package:img_syncer/design_tokens.dart';

class BackgroundSyncSettingRoute extends StatefulWidget {
  const BackgroundSyncSettingRoute({Key? key}) : super(key: key);

  @override
  _BackgroundSyncSettingRouteState createState() =>
      _BackgroundSyncSettingRouteState();
}

class _BackgroundSyncSettingRouteState extends State<BackgroundSyncSettingRoute>
    with WidgetsBindingObserver {
  bool _backgroundSyncEnabled = false;
  bool _backgroundSyncWifiOnly = true;
  Duration _backgroundSyncInterval = const Duration(minutes: 60 * 12);
  List<AssetPathEntity> albums = [];
  bool _notificationDenied = false;
  bool? _androidNotificationPermissionGranted;
  String? _androidNotificationPermissionError;
  bool _requestingAndroidNotificationPermission = false;
  int _backgroundRefreshStatus = 2; // 0=restricted, 1=denied, 2=available
  static const _androidNotificationChannel =
      MethodChannel('com.guevaraya.img_syncer/notificationPermission');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSettings();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (Platform.isAndroid && state == AppLifecycleState.resumed) {
      _loadAndroidNotificationPermission();
    }
  }

  Future<void> _loadAndroidNotificationPermission() async {
    try {
      final granted = await _androidNotificationChannel
          .invokeMethod<bool>('hasNotificationPermission');
      if (granted == null) {
        throw StateError('Android returned no notification permission status');
      }
      if (!mounted) return;
      setState(() {
        _androidNotificationPermissionGranted = granted;
        _androidNotificationPermissionError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _androidNotificationPermissionGranted = false;
        _androidNotificationPermissionError = error.toString();
      });
    }
  }

  Future<bool> _requestAndroidNotificationPermission() async {
    setState(() {
      _requestingAndroidNotificationPermission = true;
    });
    try {
      final granted = await _androidNotificationChannel
          .invokeMethod<bool>('requestNotificationPermission');
      if (granted == null) {
        throw StateError('Android returned no notification permission result');
      }
      if (!mounted) return false;
      setState(() {
        _androidNotificationPermissionGranted = granted;
        _androidNotificationPermissionError = null;
      });
      if (!granted) {
        _showNotificationPermissionDenied();
      }
      return granted;
    } catch (error) {
      if (mounted) {
        setState(() {
          _androidNotificationPermissionGranted = false;
          _androidNotificationPermissionError = error.toString();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
      return false;
    } finally {
      if (mounted) {
        setState(() {
          _requestingAndroidNotificationPermission = false;
        });
      }
    }
  }

  void _showNotificationPermissionDenied() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.androidNotificationPermissionDesc),
        action: SnackBarAction(
          label: l10n.openSetting,
          onPressed: _openAndroidNotificationSettings,
        ),
      ),
    );
  }

  Future<void> _openAndroidNotificationSettings() async {
    try {
      await _androidNotificationChannel.invokeMethod<void>(
        'openNotificationSettings',
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    }
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final savedInterval = prefs.getInt('backgroundSyncInterval') ?? 60 * 12;
    final intervalMinutes = Platform.isAndroid &&
            savedInterval < minAndroidBackgroundSyncIntervalMinutes
        ? minAndroidBackgroundSyncIntervalMinutes
        : savedInterval;
    if (intervalMinutes != savedInterval) {
      await prefs.setInt('backgroundSyncInterval', intervalMinutes);
    }
    setState(() {
      _backgroundSyncEnabled = prefs.getBool('backgroundSyncEnabled') ?? false;
      _backgroundSyncWifiOnly = prefs.getBool('backgroundSyncWifiOnly') ?? true;
      _backgroundSyncInterval = Duration(minutes: intervalMinutes);
    });
    if (Platform.isAndroid) {
      await _loadAndroidNotificationPermission();
    }
    if (Platform.isIOS && _backgroundSyncEnabled) {
      final granted = await LocalNotifier.checkAuthorizationStatus();
      if (mounted) {
        setState(() {
          _notificationDenied = !granted;
        });
      }
    }
    if (Platform.isIOS) {
      try {
        final result =
            await const MethodChannel('com.guevaraya.img_syncer/notifications')
                .invokeMethod('getBackgroundRefreshStatus');
        if (mounted) {
          setState(() {
            _backgroundRefreshStatus = result as int;
          });
        }
      } catch (_) {
        // 非 iOS 平台或 channel 未注册时忽略
      }
    }
    final re = await requestPermission();
    if (!re) return;
    albums = await PhotoManager.getAssetPathList(type: RequestType.common);
    for (var path in albums) {
      if (path.name == 'Recent') {
        albums.remove(path);
        break;
      }
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Theme.of(context).appBarTheme.backgroundColor,
        iconTheme: Theme.of(context).iconTheme,
        elevation: 0,
        title: Text(l10n.backgroundSync,
            style: Theme.of(context).textTheme.titleLarge),
      ),
      body: ListView(
        children: [
          if (Platform.isIOS)
            Card(
              margin: const EdgeInsets.all(AppSpacing.paddingStandard),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.medium),
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.paddingStandard),
                child: Text(
                  l10n.iosBackgroundSyncDescription,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ),
          if (Platform.isIOS && _backgroundRefreshStatus != 2)
            Card(
              margin: const EdgeInsets.all(AppSpacing.paddingStandard),
              color: Theme.of(context).colorScheme.errorContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.medium),
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.paddingStandard),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            l10n.backgroundRefreshDisabledTitle,
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onErrorContainer,
                                ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      l10n.backgroundRefreshDisabledDesc,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color:
                                Theme.of(context).colorScheme.onErrorContainer,
                          ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () {
                          launchUrl(Uri.parse('app-settings:'));
                        },
                        icon: Icon(
                          Icons.open_in_new,
                          size: 16,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        label: Text(l10n.backgroundRefreshDisabledAction),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (Platform.isAndroid &&
              _androidNotificationPermissionGranted == false)
            Card(
              margin: const EdgeInsets.all(AppSpacing.paddingStandard),
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.paddingStandard),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.androidNotificationPermissionTitle,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      _androidNotificationPermissionError ??
                          l10n.androidNotificationPermissionDesc,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: _requestingAndroidNotificationPermission
                            ? null
                            : _requestAndroidNotificationPermission,
                        icon: const Icon(Icons.notifications_active_outlined),
                        label: Text(
                          l10n.androidNotificationPermissionAction,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ListTile(
            title: Text(l10n.enableBackgroundSync),
            trailing: Switch(
              value: _backgroundSyncEnabled,
              onChanged: _requestingAndroidNotificationPermission
                  ? null
                  : (value) async {
                      if (value && Platform.isAndroid) {
                        final granted =
                            await _requestAndroidNotificationPermission();
                        if (!granted) return;
                      }
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setBool('backgroundSyncEnabled', value);
                      setState(() {
                        _backgroundSyncEnabled = value;
                      });
                      if (value && Platform.isIOS) {
                        final granted =
                            await LocalNotifier.requestNotificationPermission();
                        if (!granted) {
                          // 不阻止 enable，但记录拒绝状态供后续 banner 显示
                        }
                        if (mounted) {
                          setState(() {
                            _notificationDenied = !granted;
                          });
                        }
                      }
                      reloadAutoSyncTimer();
                    },
            ),
          ),
          ListTile(
            title: Text(l10n.syncOnlyOnWifi),
            trailing: Switch(
              value: _backgroundSyncWifiOnly,
              onChanged: (value) async {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setBool('backgroundSyncWifiOnly', value);
                setState(() {
                  _backgroundSyncWifiOnly = value;
                });
                reloadAutoSyncTimer();
              },
            ),
          ),
          if (!Platform.isIOS)
            ListTile(
              title: Text(l10n.syncInterval),
              trailing: DropdownMenu<Duration>(
                initialSelection: _backgroundSyncInterval,
                dropdownMenuEntries: [
                  DropdownMenuEntry(
                    value: const Duration(minutes: 15),
                    label: '15 ${l10n.minite}',
                  ),
                  DropdownMenuEntry(
                    value: const Duration(hours: 1),
                    label: '1 ${l10n.hour}',
                  ),
                  DropdownMenuEntry(
                    value: const Duration(hours: 3),
                    label: '3 ${l10n.hour}',
                  ),
                  DropdownMenuEntry(
                    value: const Duration(hours: 6),
                    label: '6 ${l10n.hour}',
                  ),
                  DropdownMenuEntry(
                    value: const Duration(hours: 12),
                    label: '12 ${l10n.hour}',
                  ),
                  DropdownMenuEntry(
                    value: const Duration(days: 1),
                    label: '1 ${l10n.day}',
                  ),
                  DropdownMenuEntry(
                    value: const Duration(days: 3),
                    label: '3 ${l10n.day}',
                  ),
                  DropdownMenuEntry(
                    value: const Duration(days: 7),
                    label: '1 ${l10n.week}',
                  ),
                ],
                onSelected: (value) async {
                  if (value == null) return;
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setInt('backgroundSyncInterval', value.inMinutes);
                  setState(() {
                    _backgroundSyncInterval = value;
                  });
                  reloadAutoSyncTimer();
                },
              ),
            ),
          if (Platform.isIOS && _backgroundSyncEnabled && _notificationDenied)
            ListTile(
              leading: Icon(
                Icons.notifications_off_outlined,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(
                l10n.notificationDenied,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
