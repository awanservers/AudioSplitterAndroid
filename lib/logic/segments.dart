/// Logika pemotongan: dari durasi + jeda/timestamp -> daftar segmen.
///
/// Porting persis dari desktop `app/splitter.py` (AudioSplitter Windows).
library;

import 'dart:math' as math;

/// Satu lagu hasil potongan. [index] 1-based.
class Segment {
  Segment({
    required this.index,
    required this.start,
    required this.end,
    this.name = '',
  });

  int index;
  double start;
  double end;
  String name;

  double get duration => math.max(0.0, end - start);

  String get label => name.isNotEmpty ? name : 'Lagu $index';

  /// Pola nama hasil: `01 - Label`.
  String get displayName => '${index.toString().padLeft(2, '0')} - $label';
}

/// [boundaries] = titik potong di antara 0 dan durasi.
List<Segment> _makeSegments(List<double> boundaries, double duration) {
  final points = <double>[
    0.0,
    ...(boundaries.where((p) => p > 0 && p < duration).toList()..sort()),
    duration,
  ];
  return [
    for (var i = 0; i < points.length - 1; i++)
      Segment(index: i + 1, start: points[i], end: points[i + 1]),
  ];
}

/// Potong di titik-titik yang diberikan (lembah volume, dll).
///
/// Titik yang terlalu dekat dengan potongan sebelumnya, atau yang akan
/// menghasilkan lagu lebih pendek dari [minTrackLength], dilewati.
List<Segment> segmentsFromCutPoints(
  double duration,
  List<double> cutPoints, {
  double minTrackLength = 30.0,
}) {
  final boundaries = <double>[];
  var lastCut = 0.0;
  for (final cut in [...cutPoints]..sort()) {
    if (cut - lastCut < minTrackLength) continue;
    if (duration - cut < minTrackLength) continue;
    boundaries.add(cut);
    lastCut = cut;
  }
  return _makeSegments(boundaries, duration);
}

/// Potong di tengah setiap jeda sunyi.
///
/// Jeda yang terlalu dekat dengan awal/akhir, atau yang akan menghasilkan
/// lagu lebih pendek dari [minTrackLength], dilewati. Ini mencegah satu
/// lagu terpecah jadi potongan kecil karena ada jeda di tengah lagu.
List<Segment> segmentsFromSilences(
  double duration,
  List<(double, double)> silences, {
  double minTrackLength = 30.0,
}) {
  // Titik potong = tengah jeda.
  return segmentsFromCutPoints(
    duration,
    [for (final (s, e) in silences) (s + e) / 2],
    minTrackLength: minTrackLength,
  );
}

/// Potong persis di timestamp yang diberikan user.
List<Segment> segmentsFromTimestamps(
  double duration,
  List<double> timestamps,
) {
  return _makeSegments(
    [for (final t in timestamps) if (t > 0 && t < duration) t],
    duration,
  );
}

/// Bagi rata berdasarkan jumlah bagian.
List<Segment> segmentsEqualCount(double duration, int count) {
  if (count < 2) {
    throw ArgumentError('Jumlah bagian minimal 2');
  }
  final step = duration / count;
  final boundaries = [for (var i = 1; i < count; i++) step * i];
  return _makeSegments(boundaries, duration);
}

/// Bagi rata berdasarkan durasi tiap bagian (menit); bagian terakhir
/// menampung sisa kalau durasi tidak habis dibagi.
List<Segment> segmentsEqualMinutes(double duration, double minutesPerPart) {
  final step = minutesPerPart * 60;
  if (step <= 0) {
    throw ArgumentError('Durasi per bagian harus > 0');
  }
  final boundaries = <double>[];
  var t = step;
  while (t < duration) {
    boundaries.add(t);
    t += step;
  }
  return _makeSegments(boundaries, duration);
}

/// Mode tanpa potong: seluruh file jadi satu segmen utuh.
///
/// Dipakai untuk lagu yang dipilih dan mau disimpan apa adanya, tanpa
/// dipotong. Export-nya menyalin file, bukan re-encode.
List<Segment> segmentsWhole(double duration, {String name = ''}) {
  return [Segment(index: 1, start: 0.0, end: duration, name: name)];
}

final _badFilenameChars = RegExp(r'[<>:"/\\|?*]');

/// Ganti karakter terlarang nama file jadi `_`; hasil kosong -> `Lagu`.
String safeFilename(String name) {
  final cleaned = name.replaceAll(_badFilenameChars, '_').trim();
  return cleaned.isEmpty ? 'Lagu' : cleaned;
}

/// Nama file hasil export, mis. `01 - Lagu 1.mp3` (sudah aman).
String fileNameFor(Segment seg, String ext) =>
    safeFilename('${seg.displayName}.$ext');
