import 'package:image_picker/image_picker.dart';

import 'active_tool_chips.dart';
import 'frame_panel.dart';
import 'guides_panel.dart';
import 'image_panel.dart';
import 'timer_panel.dart';
import 'tool_panel_registry.dart';
import 'values_panel.dart';

/// Registers every tool panel and chip source the app has. Later stories add
/// their line here; `MainScreen` does not change.
ToolPanelRegistry buildToolRegistry({ImagePicker? picker}) {
  final registry = ToolPanelRegistry()
    ..register(imagePanel(picker: picker))
    ..register(framePanel())
    ..register(guidesPanel())
    ..register(valuesPanel())
    ..register(timerPanel())
    ..registerChipSource(sceneChips)
    ..registerChipSource(guideChips)
    ..registerChipSource(filterChips)
    ..registerChipSource(timerChips);
  return registry;
}
