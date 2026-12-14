import 'package:material_ui/material_ui.dart';

/// The 5 chat themes, same as normal chats and the phone.
class CompanionTheme {
  const CompanionTheme(this.mine, this.their, this.wallpaper);
  final Color mine;
  final Color their;
  final String wallpaper;
}

const _base =
    'https://storage.googleapis.com/flutterflow-io-6f20.appspot.com/projects/nexu-xidy5i/assets';

const companionThemes = <String, CompanionTheme>{
  'theme1': CompanionTheme(
    Color(0xFFED50E4),
    Color(0xFFF1F5F9),
    '$_base/hs3ncoawy90q/schatzapp_wallpaper..png',
  ),
  'theme2': CompanionTheme(
    Color(0xFFED50E4),
    Color(0xFFF1F5F9),
    '$_base/okzb2earxxuk/.4.png',
  ),
  'theme3': CompanionTheme(
    Color(0xFF3B82F6),
    Color(0xFFFFFFFF),
    '$_base/pt8bmcae9po5/schatzapp_wallpaper.3.png',
  ),
  'theme4': CompanionTheme(
    Color(0xFF0E8BAB),
    Color(0xFFE2E8F0),
    '$_base/f3oes5poj8fa/schatzapp_wallpaper.2.png',
  ),
  'theme5': CompanionTheme(
    Color(0xFF935CCC),
    Color(0xFFF0F0F0),
    '$_base/f62pmt3pghhs/schatzapp_wallpaper.png',
  ),
};

CompanionTheme themeFor(String? key) =>
    companionThemes[key] ?? companionThemes['theme5']!;
