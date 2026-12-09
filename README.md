# AudioSplitter Android

Versi Android dari AudioSplitter: potong file audio mix panjang (misalnya
mix DJ 20 lagu, 2 jam) menjadi lagu satuan langsung di HP. Dibangun dengan
Flutter + kode native Kotlin, encoder MP3 LAME. Minimum Android 10,
khusus HP arm64 (hampir semua HP keluaran 2021 ke atas).

## Fitur

Wizard 4 langkah, tema dark SATSET:

1. **Pilih lagu** — pilih file mix dari penyimpanan HP, lihat info lagu
   (judul, artis, album, durasi, format, bitrate, sample rate, channel).
2. **Pengaturan split** — 6 mode:
   - Deteksi sunyi (jeda antar lagu)
   - Lembah volume (untuk mix DJ tanpa jeda sunyi)
   - Bagi rata berdasarkan jumlah lagu
   - Bagi rata per menit
   - Timestamp manual
   - Tanpa potong (satu lagu utuh, file asli disalin apa adanya)
3. **Nama hasil** — daftar segmen, nama bisa diedit, pola `01 - Nama.mp3`.
4. **Export** — progress per lagu + persen keseluruhan, bisa dibatalkan;
   file parsial dari export yang batal/gagal otomatis dihapus.

Hasil export MP3 192 kbps (stereo bila sumber stereo, mono bila mono)
tersimpan di folder **`Music/AudioSplitter`** dan langsung muncul di
aplikasi musik HP. Mode "Tanpa potong" mempertahankan format dan kualitas
file asli tanpa re-encode.

Batas v1: tanpa download YouTube, tanpa preview audio, tanpa
pecah-ulang segmen.

## Cara install (sideload)

APK tidak dipublish ke Play Store, jadi install manual:

1. Download `AudioSplitterAndroid-vX.Y.Z.apk` dari halaman Releases repo ini.
2. Buka file APK-nya dari aplikasi Files / notifikasi download.
3. Bila muncul peringatan "install dari sumber tidak dikenal", izinkan
   untuk aplikasi yang membuka APK tersebut (Pengaturan → Izinkan dari
   sumber ini), lalu ulangi install.
4. Play Protect mungkin menampilkan peringatan karena APK tidak dikenal
   Google — pilih "Tetap install" / "Install anyway" bila yakin APK-nya
   dari repo ini.

### Catatan signing

APK v1 ditandatangani **debug key** bawaan Flutter, bukan keystore rilis
resmi. Konsekuensinya: update ke versi berikutnya **mungkin harus
uninstall dulu** sebelum install versi baru (bila tanda tangannya berbeda,
Android menolak update di tempat). Hasil export di `Music/AudioSplitter`
tidak ikut terhapus saat uninstall.

TODO: keystore rilis lewat GitHub Secrets (`KEYSTORE_BASE64`,
`KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`) — jalurnya sudah
didokumentasikan di `.github/workflows/build-android.yml`, workflow tetap
jalan dengan debug signing selama secret belum diisi.

## Teknis

- UI + logika split: Flutter/Dart (`lib/`).
- Native Kotlin (`android/app/src/main/kotlin/com/awanservers/audiosplitter/`):
  pilih file via SAF, metadata `MediaMetadataRetriever`, decode streaming
  `MediaExtractor` + `MediaCodec` (analisis RMS per detik dan export per
  segmen, PCM utuh tidak pernah dimuat ke memori), tulis hasil via
  MediaStore ke `Music/AudioSplitter` tanpa izin storage luas.
- Encoder MP3: **LAME 3.100** lewat JNI/CMake
  (`android/app/src/main/cpp/`). Source resmi LAME diunduh saat build
  dari <https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz>
  (SHA256 terverifikasi di `CMakeLists.txt`), tidak di-vendor ke repo.
- Build: GitHub Actions (`.github/workflows/build-android.yml`) —
  `flutter analyze`, `flutter test`, lalu
  `flutter build apk --release --target-platform android-arm64`;
  push tag `v*` membuat Release berisi APK.

## Lisensi

Kode aplikasi ini milik pemilik repo. Encoder MP3 memakai **LAME** yang
berlisensi **LGPL** (GNU Lesser General Public License); source LAME
3.100 tersedia di <https://lame.sourceforge.io/> dan tautan unduhan di
atas. LAME dibundel sebagai library native di dalam APK; mengganti
library tersebut dapat dilakukan dengan membangun ulang dari source repo
ini.
