import 'dart:collection';
import 'dart:typed_data';

/// Downloads the thumbnail bytes of an image; null on failure.
typedef ThumbFetcher = Future<Uint8List?> Function(String imageId);

/// In-memory LRU cache of library thumbnails (JPEG bytes). Concurrent requests
/// for the same image share one download; failures are not cached.
class ThumbCache {
  ThumbCache({required this.fetch, this.capacity = 200}) : assert(capacity > 0);

  final ThumbFetcher fetch;
  final int capacity;

  final LinkedHashMap<String, Uint8List> _entries = LinkedHashMap();
  final Map<String, Future<Uint8List?>> _inflight = {};

  int get length => _entries.length;

  bool contains(String imageId) => _entries.containsKey(imageId);

  /// The cached bytes, marking them most recently used; null when absent.
  Uint8List? peek(String imageId) {
    final bytes = _entries.remove(imageId);
    if (bytes != null) _entries[imageId] = bytes;
    return bytes;
  }

  Future<Uint8List?> get(String imageId) {
    final hit = peek(imageId);
    if (hit != null) return Future.value(hit);
    final running = _inflight[imageId];
    if (running != null) return running;
    late final Future<Uint8List?> future;
    future = _load(imageId, () => identical(_inflight[imageId], future));
    _inflight[imageId] = future;
    return future;
  }

  /// [current] says whether this load is still the one registered for the
  /// image: an evict (or a newer load) while it ran makes its bytes stale.
  Future<Uint8List?> _load(String imageId, bool Function() current) async {
    try {
      final bytes = await fetch(imageId);
      if (bytes != null && current()) {
        _entries.remove(imageId);
        _entries[imageId] = bytes;
        while (_entries.length > capacity) {
          _entries.remove(_entries.keys.first);
        }
      }
      return bytes;
    } catch (_) {
      return null;
    } finally {
      if (current()) _inflight.remove(imageId);
    }
  }

  /// Drops one image (deleted on the TV).
  void evict(String imageId) {
    _entries.remove(imageId);
    _inflight.remove(imageId);
  }

  void clear() {
    _entries.clear();
    _inflight.clear();
  }
}
