import 'dart:io';

/// Uygulama Türkçe mi konuşuyor? Sistemin dilini izler; ne Türkçe ne İngilizce
/// olan bir sistemde İngilizcedir.
bool isTurkish = prefersTurkish([Platform.localeName]);

/// Bir yazının iki dildeki hali. Yan yana dururlar ki biri değişince öteki
/// unutulmasın.
String tr(String turkish, String english) => isTurkish ? turkish : english;

/// [languages] ("tr-TR", "en"...) tercih sırasındadır; bildiğimiz ilk dil sayılır.
bool prefersTurkish(Iterable<String> languages) {
  for (final language in languages) {
    final code = language.trim().toLowerCase().split(RegExp('[-_;]')).first;
    if (code == 'tr') return true;
    if (code == 'en') return false;
  }
  return false;
}

String countFiles(int count) =>
    tr('$count dosya', count == 1 ? '1 file' : '$count files');

String formatPercent(double part) {
  final percent = (part * 100).floor();
  return tr('%$percent', '$percent%');
}
