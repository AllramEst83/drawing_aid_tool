import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';

/// Starts every test in the file on a portrait screen, 600 x 600 dp: as tall
/// as the old default window, so the same panels show. The default window is
/// 800 x 600, which is landscape and now gets the landscape layout; tests that
/// set their own size still override this.
///
/// Call it from `main`, before the tests.
void startInPortrait() {
  setUp(() {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(600, 600);
    view.devicePixelRatio = 1;
    addTearDown(view.reset);
  });
}
