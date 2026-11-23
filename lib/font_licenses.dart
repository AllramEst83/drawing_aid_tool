import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Lists the bundled fonts' SIL Open Font Licences on the licences page.
void registerFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final (name, asset) in [
      ('Inter', 'assets/fonts/Inter-OFL.txt'),
      ('Space Grotesk', 'assets/fonts/SpaceGrotesk-OFL.txt'),
    ]) {
      try {
        final text = await rootBundle.loadString(asset);
        yield LicenseEntryWithLineBreaks([name], text);
      } catch (_) {}
    }
  });
}
