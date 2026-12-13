import 'dart:async';
import 'dart:typed_data';

import 'package:event_bus/event_bus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:img_syncer/asset.dart';
import 'package:img_syncer/event_bus.dart';
import 'package:img_syncer/global.dart';
import 'package:img_syncer/l10n/app_localizations_en.dart';
import 'package:img_syncer/state_model.dart';
import 'package:img_syncer/sync_body.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Asset extends Asset {
  _Asset(String id)
      : super(
          local: AssetEntity(
            id: id,
            typeInt: 1,
            width: 10,
            height: 10,
            createDateSecond: 1704067200,
            modifiedDateSecond: 1704067200,
            title: '$id.jpg',
          ),
        ) {
    localTitle = '$id.jpg';
  }

  @override
  Future<Uint8List> thumbnailDataAsync() => Completer<Uint8List>().future;
}

void main() {
  testWidgets('counts selected local files and updates after successful upload',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    eventBus = EventBus();
    stateModel = StateModel();
    assetModel = AssetModel();
    settingModel = SettingModel();
    l10n = AppLocalizationsEn();
    assetModel.localAssets = [_Asset('a'), _Asset('b'), _Asset('c')];
    stateModel.setSyncedPhotos(['a', 'outside', 'outside']);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: stateModel),
          ChangeNotifierProvider.value(value: assetModel),
        ],
        child: const MaterialApp(home: SyncBody(localFolder: 'Camera')),
      ),
    );
    expect(find.text('Synced 1 / 3 files'), findsOneWidget);

    stateModel.finishUpload('b', true);
    await tester.pump();
    expect(find.text('Synced 2 / 3 files'), findsOneWidget);

    stateModel.finishUpload('c', false);
    await tester.pump();
    expect(find.text('Synced 2 / 3 files'), findsOneWidget);
  });
}
