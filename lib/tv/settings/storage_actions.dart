import '../library/library_module.dart';
import '../scene/scene_module.dart';
import '../server/hub_server.dart';
import 'tv_settings.dart';

/// The destructive storage and reset actions of the TV settings panel. The
/// confirms live in the UI; these only do the work.
class StorageActions {
  StorageActions({
    required this.library,
    required this.scene,
    required this.server,
    required this.settings,
  });

  final LibraryModule library;
  final SceneModule scene;
  final HubServer server;
  final TvSettingsController settings;

  /// "Remove oldest unused": runs the library cleanup, returns how many
  /// images were removed.
  Future<int> removeOldestUnused() async {
    final result = await library.cleanup();
    final deleted = result['deleted'];
    return deleted is List ? deleted.length : 0;
  }

  /// "Delete all images": every image goes and the scene shows nothing.
  Future<int> deleteAllImages() async {
    final id = scene.current.imageId;
    final n = await library.deleteAll();
    if (id != null) await scene.clearImage(id);
    return n;
  }

  /// "Reset settings".
  Future<void> resetSettings() => settings.reset();

  /// "Factory reset": images, scene, pairings (sockets close) and settings.
  Future<void> factoryReset() async {
    // Settings first, so the empty scene gets the default background.
    await settings.reset();
    await deleteAllImages();
    await scene.resetScene();
    for (final a in await server.db.albumsWithCounts()) {
      await server.db.deleteAlbum(a.id);
    }
    await server.forgetPairings();
    await server.store.setUpdateSource(null);
    await server.store.setTvName(null);
  }
}
