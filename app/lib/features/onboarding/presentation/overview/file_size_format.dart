import 'package:intl/intl.dart';

const _units = ['B', 'KB', 'MB', 'GB', 'TB'];

// Binary multiples labelled KB/MB/GB/TB, as in the Vikunja web frontend.
String formatFileSize(int bytes, String locale) {
  var size = bytes.toDouble();
  var unit = 0;
  while (size >= 1024 && unit < _units.length - 1) {
    size /= 1024;
    unit++;
  }
  final number = NumberFormat.decimalPattern(locale)..maximumFractionDigits = 1;
  return '${number.format(size)} ${_units[unit]}';
}
