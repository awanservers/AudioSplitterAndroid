import 'package:flutter_test/flutter_test.dart';

import 'package:audiosplitter_android/logic/detection.dart';
import 'package:audiosplitter_android/logic/segments.dart';
import 'package:audiosplitter_android/logic/timeparse.dart';

/// Seri RMS datar [base] dB sepanjang [length] jendela, dengan lembah
/// selebar 5 jendela (tengah +- 2) di tiap `(tengah, nilaiDb)` di [dips].
List<double> seriesWithDips(
  int length,
  List<(int, double)> dips, {
  double base = -10.0,
}) {
  final series = List<double>.filled(length, base);
  for (final (center, value) in dips) {
    for (var i = center - 2; i <= center + 2; i++) {
      series[i] = value;
    }
  }
  return series;
}

void main() {
  group('detectSilencesFromRms', () {
    test('lagu-jeda-lagu: satu jeda di posisi benar', () {
      final rms = <double>[
        ...List.filled(60, -10.0),
        ...List.filled(4, -50.0),
        ...List.filled(60, -10.0),
      ];
      expect(detectSilencesFromRms(rms), [(60.0, 64.0)]);
    });

    test('jeda terlalu pendek ditolak', () {
      final rms = <double>[
        ...List.filled(60, -10.0),
        -50.0,
        ...List.filled(60, -10.0),
      ];
      expect(detectSilencesFromRms(rms, minDuration: 2.0), isEmpty);
    });

    test('ambang: tepat di noiseDb sunyi, di atasnya tidak', () {
      expect(detectSilencesFromRms([-35.0, -35.0]), [(0.0, 2.0)]);
      expect(detectSilencesFromRms([-34.0, -34.0]), isEmpty);
    });

    test('windowSec menskalakan waktu jeda', () {
      final rms = [-10.0, -50.0, -50.0, -50.0, -10.0];
      expect(
        detectSilencesFromRms(rms, windowSec: 0.5),
        [(0.5, 2.0)],
      );
    });

    test('jeda menyentuh ujung seri tetap tercatat', () {
      final rms = <double>[...List.filled(10, -10.0), ...List.filled(3, -50.0)];
      expect(detectSilencesFromRms(rms), [(10.0, 13.0)]);
    });
  });

  group('detectVolumeValleysFromRms', () {
    test('lembah dalam di tengah jadi satu potongan di tengah lembah', () {
      final series = seriesWithDips(200, [(100, -20.0)]);
      expect(detectVolumeValleysFromRms(series), [100.0]);
    });

    test('lembah dangkal di bawah prominence ditolak', () {
      final series = List<double>.filled(200, -10.0)..[100] = -14.0;
      expect(detectVolumeValleysFromRms(series), isEmpty);
    });

    test('seri datar tidak menghasilkan potongan', () {
      expect(
        detectVolumeValleysFromRms(List.filled(200, -10.0)),
        isEmpty,
      );
    });

    test('dua lembah terlalu dekat: yang lebih dalam menang', () {
      final series = seriesWithDips(300, [(100, -25.0), (120, -20.0)]);
      expect(detectVolumeValleysFromRms(series), [100.0]);
    });

    test('dua lembah sama dalam terlalu dekat: yang lebih akhir menang', () {
      // Persis desktop: sorted(candidates, reverse=True) mengurutkan
      // (kedalaman, waktu) menurun, jadi seri kedalaman -> waktu besar dulu.
      final series = seriesWithDips(300, [(100, -20.0), (120, -20.0)]);
      expect(detectVolumeValleysFromRms(series), [120.0]);
    });

    test('dua lembah berjauhan keduanya diterima, terurut naik', () {
      final series = seriesWithDips(400, [(250, -20.0), (100, -20.0)]);
      expect(detectVolumeValleysFromRms(series), [100.0, 250.0]);
    });

    test('lembah terlalu dekat awal rentang ditolak', () {
      final series = seriesWithDips(200, [(10, -20.0)]);
      expect(detectVolumeValleysFromRms(series), isEmpty);
    });

    test('start menggeser waktu potong jadi absolut', () {
      final series = seriesWithDips(200, [(100, -20.0)]);
      expect(detectVolumeValleysFromRms(series, start: 1000.0), [1100.0]);
    });

    test('seri terlalu pendek kosong', () {
      expect(detectVolumeValleysFromRms([-10.0, -50.0]), isEmpty);
    });
  });

  group('segmentsFromCutPoints / segmentsFromSilences', () {
    test('potongan terlalu dekat ujung dan sesamanya ditolak', () {
      final segs = segmentsFromCutPoints(300, [10, 100, 115, 290]);
      expect(segs.length, 2);
      expect((segs[0].start, segs[0].end), (0.0, 100.0));
      expect((segs[1].start, segs[1].end), (100.0, 300.0));
    });

    test('titik potong tidak urut tetap menghasilkan segmen urut', () {
      final segs = segmentsFromCutPoints(300, [200, 100]);
      expect(segs.map((s) => s.start), [0.0, 100.0, 200.0]);
      expect(segs.map((s) => s.index), [1, 2, 3]);
    });

    test('sunyi dipotong di tengah jeda', () {
      final segs = segmentsFromSilences(124, [(60.0, 64.0)]);
      expect(segs.length, 2);
      expect(segs[0].end, 62.0);
      expect(segs[1].start, 62.0);
    });

    test('jeda dekat awal tidak memecah lagu pertama', () {
      final segs = segmentsFromSilences(300, [(2.0, 6.0)]);
      expect(segs.length, 1);
      expect(segs.single.duration, 300.0);
    });
  });

  group('bagi rata', () {
    test('jumlah: 600 detik jadi 4 bagian sama panjang', () {
      final segs = segmentsEqualCount(600, 4);
      expect(segs.length, 4);
      expect(segs.map((s) => s.duration), [150.0, 150.0, 150.0, 150.0]);
      expect(segs.last.end, 600.0);
    });

    test('jumlah < 2 melempar ArgumentError', () {
      expect(() => segmentsEqualCount(600, 1), throwsArgumentError);
    });

    test('menit: sisa masuk bagian terakhir', () {
      final segs = segmentsEqualMinutes(1000, 5);
      expect(segs.length, 4);
      expect(segs.map((s) => s.start), [0.0, 300.0, 600.0, 900.0]);
      expect(segs.last.duration, 100.0);
    });

    test('menit pas habis: tidak ada bagian kosong di ujung', () {
      final segs = segmentsEqualMinutes(600, 5);
      expect(segs.length, 2);
      expect(segs.last.end, 600.0);
    });

    test('menit <= 0 melempar ArgumentError', () {
      expect(() => segmentsEqualMinutes(600, 0), throwsArgumentError);
    });
  });

  group('timestamp', () {
    test('parseTimestamp: detik, menit:detik, jam:menit:detik', () {
      expect(parseTimestamp('90'), 90.0);
      expect(parseTimestamp('1:30'), 90.0);
      expect(parseTimestamp('01:02:30'), 3750.0);
      expect(parseTimestamp(' 2:00 '), 120.0);
    });

    test('parseTimestamp kosong/format salah melempar FormatException', () {
      expect(() => parseTimestamp(''), throwsFormatException);
      expect(() => parseTimestamp('abc'), throwsFormatException);
      expect(() => parseTimestamp('1:2:3:4'), throwsFormatException);
    });

    test('parseTimestampList: judul, komentar, kosong, duplikat', () {
      const text = '''
00:00 - Intro
# komentar diabaikan

1:30 - Lagu Kedua
90
0:45
''';
      expect(parseTimestampList(text), [0.0, 45.0, 90.0]);
    });

    test('segmentsFromTimestamps membuang di luar durasi', () {
      final segs = segmentsFromTimestamps(300, [60, 180, 999, -5]);
      expect(segs.length, 3);
      expect(segs.map((s) => s.start), [0.0, 60.0, 180.0]);
      expect(segs.last.end, 300.0);
    });
  });

  group('penamaan', () {
    test('label dan displayName default', () {
      final seg = Segment(index: 1, start: 0, end: 60);
      expect(seg.label, 'Lagu 1');
      expect(seg.displayName, '01 - Lagu 1');
      expect(Segment(index: 12, start: 0, end: 60).displayName, '12 - Lagu 12');
    });

    test('nama editan dipakai di label dan displayName', () {
      final seg = Segment(index: 3, start: 0, end: 60, name: 'Halo Dunia');
      expect(seg.label, 'Halo Dunia');
      expect(seg.displayName, '03 - Halo Dunia');
    });

    test('duration tidak pernah negatif', () {
      expect(Segment(index: 1, start: 50, end: 40).duration, 0.0);
    });

    test('safeFilename mengganti semua karakter terlarang', () {
      expect(safeFilename('a<b>c:d"e/f\\g|h?i*j'), 'a_b_c_d_e_f_g_h_i_j');
      expect(safeFilename('  nama  '), 'nama');
      expect(safeFilename('   '), 'Lagu');
      expect(safeFilename(''), 'Lagu');
    });

    test('fileNameFor pola 01 - Nama.mp3 dan aman', () {
      final seg = Segment(index: 1, start: 0, end: 60, name: 'A/B: C');
      expect(fileNameFor(seg, 'mp3'), '01 - A_B_ C.mp3');
      expect(fileNameFor(Segment(index: 2, start: 0, end: 60), 'mp3'),
          '02 - Lagu 2.mp3');
    });
  });

  group('tanpa potong + formatTime', () {
    test('segmentsWhole satu segmen utuh dengan nama', () {
      final segs = segmentsWhole(213.5, name: 'Lagu Saya');
      expect(segs.length, 1);
      expect(segs.single.index, 1);
      expect(segs.single.start, 0.0);
      expect(segs.single.end, 213.5);
      expect(segs.single.label, 'Lagu Saya');
      expect(segmentsWhole(60).single.label, 'Lagu 1');
    });

    test('formatTime MM:SS dan HH:MM:SS', () {
      expect(formatTime(0), '00:00');
      expect(formatTime(65), '01:05');
      expect(formatTime(3599), '59:59');
      expect(formatTime(3600), '01:00:00');
      expect(formatTime(3725), '01:02:05');
      expect(formatTime(-5), '00:00');
    });
  });
}
