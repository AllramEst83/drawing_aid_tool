import 'dart:async';

import 'package:flutter/material.dart';

import '../phone_controller.dart';
import '../settings/phone_settings.dart';
import 'active_tool_chips.dart';

/// The five tabs of the bottom toolbar.
enum ToolTab {
  image('Image', Icons.photo_library_outlined),
  frame('Frame', Icons.crop_rotate),
  guides('Guides', Icons.grid_on),
  valuesTab('Values', Icons.contrast),
  timer('Timer', Icons.timer_outlined);

  const ToolTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// What a panel gets from the main screen.
class ToolPanelContext {
  const ToolPanelContext({
    required this.controller,
    required this.online,
    required this.close,
    this.settings,
  });

  final PhoneAppController controller;
  final PhoneSettingsController? settings;

  /// False while the TV is unreachable: actions must be disabled.
  final bool online;

  /// Closes the sheet.
  final VoidCallback close;
}

typedef ToolPanelBuilder = Widget Function(
  BuildContext context,
  ToolPanelContext tools,
);

/// One tool panel: a feature registers `{tab, title, builder, onReset?}`.
class ToolPanel {
  const ToolPanel({
    required this.tab,
    required this.title,
    required this.builder,
    this.onReset,
    this.footer,
  });

  final ToolTab tab;
  final String title;
  final ToolPanelBuilder builder;

  /// Pinned under the scrolling body, always in reach (Values: Hold to
  /// compare).
  final ToolPanelBuilder? footer;

  /// Runs when the user taps the panel's "Reset" action.
  final FutureOr<void> Function(ToolPanelContext tools)? onReset;
}

/// Tool panels by tab, plus sources of active-tool chips. Stories 10-15
/// register theirs at start-up; `MainScreen` knows nothing about tools.
class ToolPanelRegistry {
  final Map<ToolTab, ToolPanel> _panels = {};
  final List<ActiveToolChipSource> _chipSources = [];

  /// Registers [panel]; a later registration for the same tab replaces it.
  void register(ToolPanel panel) => _panels[panel.tab] = panel;

  ToolPanel? panelFor(ToolTab tab) => _panels[tab];

  /// Adds a source of chips (a tool that is switched on shows one).
  void registerChipSource(ActiveToolChipSource source) =>
      _chipSources.add(source);

  /// Every chip of every source, in registration order.
  List<ActiveToolChip> chips(PhoneAppController controller) => [
    for (final source in _chipSources) ...source(controller),
  ];
}
