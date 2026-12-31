import 'language.dart';

/// [turkish] verilmezse uygulamanın dilinde. Sayı ile birim satır sonunda ayrılmaz.
String formatBytes(num bytes, {bool? turkish}) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = unit == 0 || value >= 100 ? 0 : 1;
  final number = value.toStringAsFixed(digits);
  return '${turkish ?? isTurkish ? number.replaceAll('.', ',') : number}\u00a0'
      '${units[unit]}';
}
