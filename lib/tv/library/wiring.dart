import '../db/hub_database.dart';
import '../scene/scene_module.dart';
import '../server/hub_server.dart';
import 'image_routes.dart';
import 'image_store.dart';
import 'library_module.dart';

/// Registers the library module, the image routes and (when given) the scene
/// module, wiring the library to the scene: the library protects the current
/// image from cleanup and clears it from the scene when it is deleted.
/// Used by the TV app and by the test rig so both run the same wiring.
LibraryModule wireLibraryAndScene({
  required HubServer server,
  required HubDatabase db,
  required ImageStore images,
  SceneModule? scene,
  Future<void> Function(String id)? beforeCleanupDelete,
}) {
  final library = LibraryModule(
    db: db,
    store: images,
    currentImageId: () => scene?.current.imageId,
    onImageDeleted: scene?.clearImage,
    usage: scene?.imageUsage,
    beforeCleanupDelete: beforeCleanupDelete,
  );
  server.registerModule(library);
  server.registerHttpHandler(ImageRoutes(server: server, store: images).handle);
  if (scene != null) server.registerModule(scene);
  return library;
}
