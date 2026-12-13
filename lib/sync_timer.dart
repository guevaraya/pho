import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:img_syncer/asset.dart';
import 'package:img_syncer/state_model.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:img_syncer/storage/storage.dart';
import 'package:img_syncer/global.dart';
import 'package:img_syncer/logger/logger.dart';
import 'package:img_syncer/sync/background_runner.dart';
import 'package:img_syncer/sync/bg_task_scheduler.dart';

Timer? autoSyncTimer;

const int minAndroidBackgroundSyncIntervalMinutes = 15;

Future<void> reloadAutoSyncTimer() async {
  autoSyncTimer?.cancel();
  autoSyncTimer = null;
  final prefs = await SharedPreferences.getInstance();

  if (Platform.isAndroid) {
    final backgroundSyncEnable =
        prefs.getBool('backgroundSyncEnabled') ?? false;
    if (!backgroundSyncEnable) {
      await cancelAndroidBackgroundSyncViaChannel();
      return;
    }
    final configuredInterval = prefs.getInt('backgroundSyncInterval') ?? 60 * 12;
    final intervalMinutes = configuredInterval < minAndroidBackgroundSyncIntervalMinutes
        ? minAndroidBackgroundSyncIntervalMinutes
        : configuredInterval;
    if (intervalMinutes != configuredInterval) {
      await prefs.setInt('backgroundSyncInterval', intervalMinutes);
    }
    await scheduleAndroidBackgroundSyncViaChannel(
      intervalMinutes: intervalMinutes,
      wifiOnly: prefs.getBool('backgroundSyncWifiOnly') ?? true,
    );
    return;
  }

  // iOS 不使用 Timer.periodic：由系统 BGProcessingTask 调度后台同步。
  // 但仍需读 backgroundSyncEnabled：用户未开后台同步时不提交 BG task，
  // 与 Android 路径行为一致（避免每次启动都无条件 schedule）。
  // scheduleBgTaskViaChannel 内部已捕获异常，模拟器上的 .unavailable 不会冒泡。
  if (Platform.isIOS) {
    final backgroundSyncEnable =
        prefs.getBool('backgroundSyncEnabled') ?? false;
    if (!backgroundSyncEnable) {
      await cancelBgTaskViaChannel();
      return;
    }
    await scheduleBgTaskViaChannel();
    return;
  }

  final backgroundSyncEnable = prefs.getBool('backgroundSyncEnabled') ?? false;
  if (!backgroundSyncEnable) return;
  final backgroundSyncInterval =
      Duration(minutes: prefs.getInt('backgroundSyncInterval') ?? 60 * 12);
  print("backgroundSyncInterval: $backgroundSyncInterval");
  autoSyncTimer = Timer.periodic(backgroundSyncInterval, (timer) async {
    print("start auto sync");
    final hasSelectedFolder = settingModel.localFolderIds?.isNotEmpty ??
        settingModel.localFolder.isNotEmpty;
    if (!hasSelectedFolder || !settingModel.isRemoteStorageSetted) {
      return;
    }
    final wifiOnly = prefs.getBool('backgroundSyncWifiOnly') ?? true;
    if (wifiOnly) {
      final results = await Connectivity().checkConnectivity();
      if (!results.contains(ConnectivityResult.wifi)) {
        return;
      }
    }
    if (stateModel.syncInProgress ||
        stateModel.isUploading() ||
        stateModel.isDownloading() ||
        stateModel.refreshingUnsynchronized) {
      return;
    }
    stateModel.syncInProgress = true;
    try {
      final entities = await getPhotos();
      final all = entities.map((entity) => Asset(local: entity)).toList();
      await refreshUnsynchronizedPhotos(assets: all);
      final uploadedIds = {for (final id in stateModel.syncedIDs) id: true};
      stateModel.needStopSync = false;
      await runSyncOnce(
        storage: storageClient,
        assets: all,
        uploadedIds: uploadedIds,
        parallelCount: defaultSyncParallelCount,
        shouldStop: () => stateModel.needStopSync,
        refreshUnSync: true,
      );
    } catch (e) {
      logger.addLog('Auto sync failed: $e');
      SnackBarManager.showSnackBar('Auto sync failed: $e');
    } finally {
      stateModel.syncInProgress = false;
    }
  });
}

Future<List<AssetEntity>> getPhotos() async {
  List<AssetEntity> all = [];
  final re = await requestPermission();
  if (!re) {
    throw StateError('Photo access permission denied');
  }
  final List<AssetPathEntity> paths = await PhotoManager.getAssetPathList(
    type: RequestType.common,
    hasAll: true,
  );
  final seenAssetIds = <String>{};
  for (var path in paths) {
    if (!settingModel.isLocalFolderSelected(path.id, path.name)) {
      continue;
    }
    final newpath = await path.fetchPathProperties(
        filterOptionGroup: FilterOptionGroup(
      orders: [
        const OrderOption(
          type: OrderOptionType.createDate,
          asc: false,
        ),
      ],
    ));
    int assetOffset = 0;
    const assetPageSize = 100;
    while (true) {
      final List<AssetEntity> assets = await newpath!.getAssetListRange(
          start: assetOffset, end: assetOffset + assetPageSize);
      if (assets.isEmpty) {
        break;
      }
      for (final asset in assets) {
        if (seenAssetIds.add(asset.id)) {
          all.add(asset);
        }
      }
      assetOffset += assets.length;
    }
  }
  return all;
}
