/// Deteksi titik potong dari seri RMS (dB per jendela waktu).
///
/// Di Android seri RMS dihitung native (Kotlin) per jendela 1 detik lalu
/// dikirim ke Dart sebagai daftar angka kecil; fungsi di sini murni
/// mengolah daftar itu. Algoritma lembah volume diporting persis dari
/// desktop `detect_volume_valleys` di `app/ffmpeg_utils.py`.
library;

import 'dart:math' as math;

/// Jeda sunyi dari seri RMS: rentang berurutan jendela dengan
/// `rmsDb <= noiseDb` yang durasinya >= [minDuration] detik.
///
/// Mengembalikan daftar `(startSec, endSec)`. [noiseDb] makin kecil
/// (misal -45) makin sensitif, makin besar (-25) makin ketat, hanya jeda
/// yang benar-benar hening. Default sama dengan desktop: -35 dB / 1 dtk.
List<(double, double)> detectSilencesFromRms(
  List<double> rmsDb, {
  double windowSec = 1.0,
  double noiseDb = -35.0,
  double minDuration = 1.0,
}) {
  final silences = <(double, double)>[];
  int? runStart;
  // i berjalan satu langkah melewati akhir supaya rentang yang menyentuh
  // ujung seri tetap tertutup.
  for (var i = 0; i <= rmsDb.length; i++) {
    final isSilent = i < rmsDb.length && rmsDb[i] <= noiseDb;
    if (isSilent) {
      runStart ??= i;
    } else if (runStart != null) {
      final startSec = runStart * windowSec;
      final endSec = i * windowSec;
      if (endSec - startSec >= minDuration) {
        silences.add((startSec, endSec));
      }
      runStart = null;
    }
  }
  return silences;
}

/// Cari titik potong di lembah volume: titik di mana volume paling rendah
/// dibanding sekitarnya, dan setidaknya [prominenceDb] lebih rendah dari
/// volume tertinggi dalam 30 detik di sekitarnya.
///
/// Lembah yang lebar/datar (beberapa jendela berurutan sama rendahnya)
/// digabung jadi satu potongan di tengahnya, supaya satu transisi tidak
/// menghasilkan beberapa potongan.
///
/// Mengembalikan daftar waktu potong (detik, absolut terhadap [start]),
/// sudah diurutkan dan berjarak minimal [minTrackLength] satu sama lain.
/// Indeks ke-i di [series] berarti waktu absolut `start + i * windowSec`.
List<double> detectVolumeValleysFromRms(
  List<double> series, {
  double windowSec = 1.0,
  double minTrackLength = 30.0,
  double prominenceDb = 3.0,
  double smoothSec = 3.0,
  double start = 0.0,
}) {
  if (series.length < 3) return [];
  // Ratakan sedikit (3 detik) supaya fluktuasi kecil tidak jadi lembah
  // palsu. Jendela rata-rata jangan lebih lebar dari lembah yang dicari.
  // toInt() memotong ke arah nol, sama seperti int() Python di desktop.
  final half = math.max(1, (smoothSec / windowSec / 2).toInt());
  final smooth = <double>[
    for (var i = 0; i < series.length; i++)
      _average(series, math.max(0, i - half), math.min(series.length, i + half + 1)),
  ];
  final localRadius = math.max(1, (5 / windowSec).toInt());
  final prominenceRadius = math.max(1, (30 / windowSec).toInt());
  // Kumpulkan indeks lembah, lalu gabung yang berurutan jadi satu.
  final groups = <List<int>>[];
  for (var i = 0; i < smooth.length; i++) {
    final value = smooth[i];
    final lo = math.max(0, i - localRadius);
    final hi = math.min(smooth.length, i + localRadius + 1);
    if (value > _minIn(smooth, lo, hi)) continue;
    final plo = math.max(0, i - prominenceRadius);
    final phi = math.min(smooth.length, i + prominenceRadius + 1);
    final depth = _maxIn(smooth, plo, phi) - value;
    if (depth < prominenceDb) continue;
    if (groups.isNotEmpty && groups.last.last == i - 1) {
      groups.last.add(i);
    } else {
      groups.add([i]);
    }
  }
  final candidates = <(double, double)>[]; // (kedalaman, waktu absolut)
  for (final group in groups) {
    final mid = group[group.length ~/ 2];
    final plo = math.max(0, mid - prominenceRadius);
    final phi = math.min(smooth.length, mid + prominenceRadius + 1);
    final depth = _maxIn(smooth, plo, phi) - smooth[mid];
    candidates.add((depth, start + mid * windowSec));
  }
  // Ambil yang paling dalam dulu, tolak yang terlalu dekat dengan
  // potongan yang sudah diterima (min. jarak lagu) atau dengan awal
  // rentang yang diperiksa. Urutan menurun (kedalaman, lalu waktu)
  // sama seperti sorted(candidates, reverse=True) di desktop: kalau
  // kedalaman seri, potongan yang lebih akhir yang menang.
  candidates.sort((a, b) {
    final byDepth = b.$1.compareTo(a.$1);
    return byDepth != 0 ? byDepth : b.$2.compareTo(a.$2);
  });
  final cuts = <double>[];
  for (final (_, cut) in candidates) {
    if (cut - start < minTrackLength) continue;
    if (cuts.any((c) => (cut - c).abs() < minTrackLength)) continue;
    cuts.add(cut);
  }
  return cuts..sort();
}

/// Rata-rata `values[lo..hi)` (hi eksklusif).
double _average(List<double> values, int lo, int hi) {
  var sum = 0.0;
  for (var i = lo; i < hi; i++) {
    sum += values[i];
  }
  return sum / (hi - lo);
}

/// Nilai terkecil di `values[lo..hi)` (hi eksklusif, rentang tidak kosong).
double _minIn(List<double> values, int lo, int hi) {
  var result = values[lo];
  for (var i = lo + 1; i < hi; i++) {
    if (values[i] < result) result = values[i];
  }
  return result;
}

/// Nilai terbesar di `values[lo..hi)` (hi eksklusif, rentang tidak kosong).
double _maxIn(List<double> values, int lo, int hi) {
  var result = values[lo];
  for (var i = lo + 1; i < hi; i++) {
    if (values[i] > result) result = values[i];
  }
  return result;
}
