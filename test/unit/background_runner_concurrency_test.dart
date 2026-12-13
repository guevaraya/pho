import 'dart:async';

import 'package:event_bus/event_bus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:img_syncer/asset.dart';
import 'package:img_syncer/event_bus.dart';
import 'package:img_syncer/proto/img_syncer.pbgrpc.dart';
import 'package:img_syncer/state_model.dart';
import 'package:img_syncer/storage/storage_interface.dart';
import 'package:img_syncer/sync/background_runner.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ControlledStorage implements RemoteStorageClient {
  final started = <String>[];
  final pending = <String, Completer<void>>{};

  @override
  Future<void> uploadAssetEntity(AssetEntity asset) {
    started.add(asset.id);
    final completer = Completer<void>();
    pending[asset.id] = completer;
    return completer.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Asset _asset(String id, {String? name}) {
  const timestamp = 1704067200;
  return Asset(
    local: AssetEntity(
      id: id,
      typeInt: 1,
      width: 10,
      height: 10,
      createDateSecond: timestamp,
      modifiedDateSecond: timestamp,
      title: name ?? '$id.jpg',
    ),
  );
}

Future<void> _waitFor(bool Function() condition) async {
  for (var i = 0; i < 100 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: 'Timed out waiting for uploads');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    stateModel = StateModel();
    assetModel = AssetModel();
    eventBus = EventBus();
  });

  test('runs up to three uploads, skips existing IDs and reports failures',
      () async {
    final storage = _ControlledStorage();
    final progress = <List<int>>[];
    final result = runSyncOnce(
      storage: storage,
      assets: [
        _asset('old'),
        _asset('a'),
        _asset('b'),
        _asset('c'),
        _asset('d'),
      ],
      uploadedIds: {'old': true},
      parallelCount: defaultSyncParallelCount,
      callbacks: SyncCallbacks(
        onProgress: (completed, total, failed) =>
            progress.add([completed, total, failed]),
      ),
      shouldStop: () => false,
    );

    await _waitFor(() => storage.started.length == 3);
    expect(storage.started, ['a', 'b', 'c']);
    storage.pending['a']!.complete();
    await _waitFor(() => storage.started.length == 4);
    storage.pending['b']!.completeError(Exception('upload failed'));
    storage.pending['c']!.complete();
    storage.pending['d']!.complete();

    final summary = await result;
    expect(summary.total, 4);
    expect(summary.succeeded, 3);
    expect(summary.failed, 1);
    expect(summary.failures.keys, ['b']);
    expect(progress.first, [0, 4, 0]);
    expect(progress.last, [4, 4, 1]);
  });

  test('does not start a waiting upload after stop is requested', () async {
    final storage = _ControlledStorage();
    var stopped = false;
    final result = runSyncOnce(
      storage: storage,
      assets: [_asset('a'), _asset('b'), _asset('c')],
      uploadedIds: {},
      parallelCount: 2,
      shouldStop: () => stopped,
    );
    await _waitFor(() => storage.started.length == 2);
    stopped = true;
    storage.pending['a']!.complete();
    storage.pending['b']!.complete();
    final summary = await result;
    expect(storage.started, ['a', 'b']);
    expect(summary.succeeded, 2);
    expect(summary.total, 3);
  });

  test('serializes uploads targeting the same destination', () async {
    final storage = _ControlledStorage();
    final result = runSyncOnce(
      storage: storage,
      assets: [_asset('a', name: 'same.jpg'), _asset('b', name: 'same.jpg')],
      uploadedIds: {},
      parallelCount: 3,
      shouldStop: () => false,
    );
    await _waitFor(() => storage.started.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(storage.started, ['a']);
    storage.pending['a']!.complete();
    await _waitFor(() => storage.started.length == 2);
    storage.pending['b']!.complete();
    expect((await result).succeeded, 2);
  });

  test('concurrent successful uploads persist every synced ID', () async {
    stateModel.finishUpload('a', true);
    stateModel.finishUpload('b', true);
    stateModel.finishUpload('c', false);
    await stateModel.saveSyncedIDs();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('synced_ids'), '["a","b"]');
  });

  test('remote comparison can use newly enumerated background assets',
      () async {
    assetModel.localAssets = [_asset('old')];
    final requests = StreamController<FilterNotUploadedRequest>();
    final received = requests.stream.toList();
    await sendFilterNotUploadedRequests(requests, assets: [_asset('new')]);
    final batches = await received;

    expect(batches.single.photos.map((photo) => photo.id), ['new']);
  });
}
