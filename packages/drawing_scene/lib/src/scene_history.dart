import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import 'scene.dart';

/// The undoable part of a [Scene]: image, view, crop, overlays, filters and
/// background. Never the revision and never the timer.
@immutable
class SceneSnapshot {
  const SceneSnapshot({
    String? imageId,
    List<Layer>? layers,
    this.view = ViewState.fit,
    this.crop = Crop.full,
    this.canvas,
    this.overlays = const [],
    this.filters = Filters.off,
    this.background = const Background(),
    // ignore: prefer_initializing_formals
  }) : _layers = layers,
       // ignore: prefer_initializing_formals
       _imageId = imageId;

  /// The undoable fields of [scene].
  factory SceneSnapshot.of(Scene scene) => SceneSnapshot(
    layers: List.unmodifiable(scene.layers),
    view: scene.view,
    crop: scene.crop,
    canvas: scene.canvas,
    overlays: List.unmodifiable(scene.overlays),
    filters: scene.filters,
    background: scene.background,
  );

  /// Parses a snapshot. Throws [FormatException] on bad data.
  factory SceneSnapshot.fromJson(Object? json) =>
      SceneSnapshot.of(Scene.fromJson(json));

  final List<Layer>? _layers;
  final String? _imageId;

  /// The images on the canvas, back to front.
  List<Layer> get layers =>
      _layers ?? (_imageId == null ? const [] : [Layer.base(_imageId)]);

  /// The image of the base layer, null for an empty canvas.
  String? get imageId => layers.isEmpty ? null : layers.first.imageId;

  /// True when any layer shows [imageId].
  bool showsImage(String imageId) => layers.any((l) => l.imageId == imageId);

  final ViewState view;
  final Crop crop;

  /// The composite's fixed board, null for a plain single image.
  final Rect? canvas;
  final List<OverlaySpec> overlays;
  final Filters filters;
  final Background background;

  Map<String, dynamic> toJson() => {
    if (imageId != null) 'imageId': imageId,
    'layers': [for (final l in layers) l.toJson()],
    'view': view.toJson(),
    'crop': crop.toJson(),
    if (canvas != null) 'canvas': rectToJson(canvas!),
    'overlays': [for (final o in overlays) o.toJson()],
    'filters': filters.toJson(),
    'background': background.toJson(),
  };

  /// [scene] with these fields put in; its timer is kept, and [rev] is set.
  Scene applyTo(Scene scene, {required int rev}) => Scene(
    layers: layers,
    view: view,
    crop: crop,
    canvas: canvas,
    overlays: overlays,
    filters: filters,
    timer: scene.timer,
    background: background,
    guidesHidden: scene.guidesHidden,
    rev: rev,
  );

  @override
  bool operator ==(Object other) =>
      other is SceneSnapshot &&
      listEquals(other.layers, layers) &&
      other.view == view &&
      other.crop == crop &&
      other.canvas == canvas &&
      listEquals(other.overlays, overlays) &&
      other.filters == filters &&
      other.background == background;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(layers),
    view,
    crop,
    canvas,
    Object.hashAll(overlays),
    filters,
    background,
  );

  @override
  String toString() => 'SceneSnapshot(${toJson()})';
}

/// One undo or redo step: the state to go to, and what the change was.
@immutable
class HistoryStep {
  const HistoryStep(this.snapshot, this.label);

  final SceneSnapshot snapshot;

  /// What the change between the two states was ("View changed").
  final String label;
}

/// Undo and redo stacks of scene snapshots, [depth] deep, oldest dropped.
class SceneHistory {
  SceneHistory({this.depth = 50});

  final int depth;
  final List<HistoryStep> _past = [];
  final List<HistoryStep> _future = [];

  int get undoCount => _past.length;
  int get redoCount => _future.length;

  /// Records a change: [before] is the state it left. Clears redo.
  void push(SceneSnapshot before, String label) {
    _past.add(HistoryStep(before, label));
    if (_past.length > depth) _past.removeRange(0, _past.length - depth);
    _future.clear();
  }

  /// Steps back from [current]. Returns the state to show, or null when there
  /// is nothing to undo.
  HistoryStep? undo(SceneSnapshot current) {
    if (_past.isEmpty) return null;
    final step = _past.removeLast();
    _future.add(HistoryStep(current, step.label));
    return step;
  }

  /// Steps forward from [current]; null when there is nothing to redo.
  HistoryStep? redo(SceneSnapshot current) {
    if (_future.isEmpty) return null;
    final step = _future.removeLast();
    _past.add(HistoryStep(current, step.label));
    if (_past.length > depth) _past.removeRange(0, _past.length - depth);
    return step;
  }

  /// Drops every entry that shows [imageId]. Returns whether any went.
  bool purgeImage(String imageId) {
    final before = _past.length + _future.length;
    _past.removeWhere((s) => s.snapshot.showsImage(imageId));
    _future.removeWhere((s) => s.snapshot.showsImage(imageId));
    return _past.length + _future.length != before;
  }

  void clear() {
    _past.clear();
    _future.clear();
  }
}
