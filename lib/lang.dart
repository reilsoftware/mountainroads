import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App language: English (default) or Chilean Spanish. Settings -> Toggles.
enum Lang { en, es }

/// The current language. Set from the saved setting by AppConfig.load (in
/// both the app and the background service).
final language = ValueNotifier<Lang>(Lang.en);

/// The text in the current language: [en] or [es] (Chilean Spanish).
String tr(String en, String es) => language.value == Lang.es ? es : en;

const _languageKey = 'language';

Future<Lang> loadLanguage() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return prefs.getString(_languageKey) == 'es' ? Lang.es : Lang.en;
}

Future<void> saveLanguage(Lang lang) async {
  await (await SharedPreferences.getInstance()).setString(_languageKey, lang.name);
  language.value = lang;
}

/// Rebuilds every widget under [context] (after a language change; many
/// texts sit in const widgets that would not rebuild otherwise).
void rebuildAll(BuildContext context) {
  void mark(Element e) {
    e.markNeedsBuild();
    e.visitChildren(mark);
  }

  (context as Element).visitChildren(mark);
}
