import 'package:flutter_test/flutter_test.dart';
import 'package:img_syncer/state_model.dart';

void main() {
  group('local folder selection', () {
    test('supports the legacy single-folder preference', () {
      final settings = SettingModel();
      settings.setLocalFolder('Camera');

      expect(settings.isLocalFolderSelected('camera-id', 'Camera'), isTrue);
      expect(settings.isLocalFolderSelected('screenshots-id', 'Screenshots'),
          isFalse);
    });

    test('supports multiple selected folders and an explicit empty selection',
        () {
      final settings = SettingModel();
      settings.setLocalFolderIds(
        ['camera-id', 'screenshots-id'],
        folderName: 'Camera',
      );

      expect(settings.isLocalFolderSelected('camera-id', 'Camera'), isTrue);
      expect(settings.isLocalFolderSelected('screenshots-id', 'Screenshots'),
          isTrue);
      expect(
          settings.isLocalFolderSelected('downloads-id', 'Downloads'), isFalse);

      settings.setLocalFolderIds([], folderName: '');
      expect(settings.isLocalFolderSelected('camera-id', 'Camera'), isFalse);
    });
  });
}
