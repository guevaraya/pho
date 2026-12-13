import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:img_syncer/design_tokens.dart';
import 'package:img_syncer/event_bus.dart';
import 'package:photo_manager/photo_manager.dart';
import 'state_model.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:img_syncer/global.dart';
import 'package:img_syncer/widgets/thumbnail_skeleton.dart';
import 'package:flutter/services.dart';

class ChooseAlbumRoute extends StatefulWidget {
  const ChooseAlbumRoute({Key? key}) : super(key: key);
  @override
  ChooseAlbumRouteState createState() => ChooseAlbumRouteState();
}

class ChooseAlbumRouteState extends State<ChooseAlbumRoute> {
  List<AssetPathEntity> albums = [];
  Set<String> selectedAlbumIds = {};
  bool albumsLoaded = false;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      getAlbums().then((value) {
        if (!mounted) return;
        setState(() {
          albums = value;
          final selectedIds = settingModel.localFolderIds;
          selectedAlbumIds = selectedIds == null
              ? value
                  .where((path) => path.name == settingModel.localFolder)
                  .map((path) => path.id)
                  .toSet()
              : value
                  .where((path) => selectedIds.contains(path.id))
                  .map((path) => path.id)
                  .toSet();
          albumsLoaded = true;
        });
      });
    });
  }

  Future<void> saveSelection() async {
    if (!albumsLoaded || albums.isEmpty || saving) return;
    setState(() {
      saving = true;
    });
    try {
      final selectedAlbums =
          albums.where((path) => selectedAlbumIds.contains(path.id)).toList();
      final ids = selectedAlbums.map((path) => path.id).toList();
      final folderName =
          selectedAlbums.isEmpty ? "" : selectedAlbums.first.name;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList("localFolderIds", ids);
      await prefs.setString("localFolder", folderName);
      stateModel.updateLastRefreshUnsyncTime(null);
      settingModel.setLocalFolderIds(ids, folderName: folderName);
      eventBus.fire(LocalRefreshEvent(refreshUnSync: true));
      if (mounted) {
        Navigator.pop(context);
      }
    } catch (e) {
      SnackBarManager.showSnackBar(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          saving = false;
        });
      }
    }
  }

  Future<List<AssetPathEntity>> getAlbums() async {
    final re = await requestPermission();
    if (!re) return [];
    final List<AssetPathEntity> paths = await PhotoManager.getAssetPathList(
        type: RequestType.common, hasAll: true);
    // sort by asset count by assetCountAsync
    // 使用Future.wait来获取所有异步值并保存到Map中
    final Map<AssetPathEntity, int> assetCountMap = {};
    await Future.wait(paths.map((path) async {
      int assetCount = await path.assetCountAsync;
      assetCountMap[path] = assetCount;
    }));

    // 使用sort方法对paths进行排序
    paths.sort((a, b) {
      int countA = assetCountMap[a] ?? 0;
      int countB = assetCountMap[b] ?? 0;
      return countB.compareTo(countA); // 从大到小排序
    });
    return paths;
  }

  Future<Uint8List?> getFirstPhotoThumbnail(AssetPathEntity path) async {
    try {
      final List<AssetEntity> entities =
          await path.getAssetListPaged(page: 0, size: 1);
      if (entities.isNotEmpty) {
        final entity = entities[0];
        final data = await entity.thumbnailDataWithSize(
            const ThumbnailSize.square(400),
            quality: 90);
        return data;
      }
    } catch (e) {
      print("[ChooseAlbum] getFirstPhotoThumbnail 失败: $e");
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    var children = <Widget>[];
    for (var path in albums) {
      children.add(
        FutureBuilder(
          future: getFirstPhotoThumbnail(path),
          builder: (context, snapshot) {
            return AlbumCard(
              path: path,
              thumbnail: snapshot.data,
              selected: selectedAlbumIds.contains(path.id),
              onToggle: () {
                setState(() {
                  if (!selectedAlbumIds.add(path.id)) {
                    selectedAlbumIds.remove(path.id);
                  }
                });
              },
            );
          },
        ),
      );
    }
    return Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: AppBar(
          backgroundColor: Theme.of(context).appBarTheme.backgroundColor,
          iconTheme: Theme.of(context).iconTheme,
          elevation: 0,
          title: Text(l10n.chooseAlbum,
              style: Theme.of(context).textTheme.titleLarge),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.selectedAlbumsCount(selectedAlbumIds.length),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                FilledButton(
                  onPressed: !albumsLoaded || albums.isEmpty || saving
                      ? null
                      : saveSelection,
                  child: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(l10n.save),
                ),
              ],
            ),
          ),
        ),
        body: CustomScrollView(
          primary: false,
          slivers: <Widget>[
            if (!albumsLoaded)
              const SliverFillRemaining(
                child: Center(child: CircularProgressIndicator()),
              )
            else if (albums.isEmpty)
              SliverFillRemaining(
                child: Center(child: Text(l10n.noLocalPhotos)),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.all(AppSpacing.sm),
                sliver: SliverGrid.count(
                  crossAxisSpacing: AppSpacing.sm,
                  mainAxisSpacing: AppSpacing.sm,
                  crossAxisCount: 2,
                  childAspectRatio: 0.75,
                  children: children,
                ),
              ),
          ],
        ));
  }
}

class AlbumCard extends StatelessWidget {
  final AssetPathEntity path;
  final Uint8List? thumbnail;
  final bool selected;
  final VoidCallback onToggle;

  const AlbumCard({
    Key? key,
    required this.path,
    required this.thumbnail,
    required this.selected,
    required this.onToggle,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                  width: constraints.maxWidth,
                  height: constraints.maxHeight - 80,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.extraSmall),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: thumbnail != null
                      ? Image.memory(thumbnail!, fit: BoxFit.cover)
                      : const ThumbnailSkeleton()),
              Container(
                  alignment: Alignment.centerLeft,
                  height: 40,
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.only(left: AppSpacing.sm),
                        child: Text(path.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyLarge),
                      ),
                    ],
                  )),
              Container(
                alignment: Alignment.centerRight,
                height: 40,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Container(
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.only(left: AppSpacing.sm),
                        child: FutureBuilder(
                          future: path.assetCountAsync,
                          builder: (context, snapshot) => Badge(
                            label: Text("${snapshot.data ?? 0}"),
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .primary
                                .withAlpha(128),
                            textStyle: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ),
                    ),
                    Checkbox(
                      value: selected,
                      semanticLabel: path.name,
                      onChanged: (_) => onToggle(),
                    ),
                  ],
                ),
              )
            ],
          );
        },
      ),
    );
  }
}
