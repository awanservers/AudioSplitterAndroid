/// Parsing timestamp ketikan user + format waktu tampilan.
///
/// Porting persis dari desktop `app/ffmpeg_utils.py`
/// (`parse_timestamp`, `parse_timestamp_list`, `format_time`).
library;

import 'dart:math' as math;

/// Terima `'90'`, `'1:30'`, `'01:02:30'` -> detik.
///
/// Kosong atau format salah melempar [FormatException].
double parseTimestamp(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('Timestamp kosong');
  }
  if (!trimmed.contains(':')) {
    return double.parse(trimmed);
  }
  final parts = [for (final p in trimmed.split(':')) double.parse(p)];
  if (parts.length == 2) {
    final [minutes, seconds] = parts;
    return minutes * 60 + seconds;
  }
  if (parts.length == 3) {
    final [hours, minutes, seconds] = parts;
    return hours * 3600 + minutes * 60 + seconds;
  }
  throw FormatException("Format waktu tidak dikenal: '$trimmed'");
}

/// Satu timestamp per baris, baris kosong dan baris `#` diabaikan.
///
/// Format `'00:00 - Judul Lagu'` diizinkan: yang diambil bagian sebelum
/// `' - '`. Hasil unik dan terurut naik.
List<double> parseTimestampList(String text) {
  final result = <double>[];
  for (var line in text.split('\n')) {
    line = line.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    // Izinkan format '00:00 - Judul Lagu' : ambil bagian sebelum '-'
    final dash = line.indexOf(' - ');
    if (dash >= 0) {
      line = line.substring(0, dash).trim();
    }
    result.add(parseTimestamp(line));
  }
  return result.toSet().toList()..sort();
}

/// Detik -> `'MM:SS'`, atau `'HH:MM:SS'` kalau >= 1 jam.
String formatTime(double seconds) {
  final total = math.max(0.0, seconds);
  // ~/ dan toInt() memotong pecahan, sama seperti int() Python di desktop.
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final secs = (total % 60).toInt();
  String two(int n) => n.toString().padLeft(2, '0');
  if (hours > 0) {
    return '${two(hours)}:${two(minutes)}:${two(secs)}';
  }
  return '${two(minutes)}:${two(secs)}';
}
