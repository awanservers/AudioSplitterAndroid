# AudioSplitter Android v1 Design

Tanggal: 2026-12-09. Scope disetujui user: Flutter, wizard 4 langkah, tema
dark SATSET (latar #0e1015, aksen cyan #22d3ee, tombol gradasi teal ke ungu),
pilih file mix + info lagu, 6 mode split, nama hasil edit pola
`01 - Nama.mp3`, hasil ke Music/AudioSplitter, export MP3 192k wajib,
tanpa download YouTube, APK sideload, minimum Android 10 (API 29).

## Arsitektur

- Dart: UI wizard + logika murni (segmen, deteksi dari seri RMS, parse
  timestamp, penamaan). Logika diporting persis dari desktop
  (`splitter.py`, `ffmpeg_utils.py`): sunyi default -35 dB / min jeda 1 dtk /
  min lagu 30 dtk; lembah volume smoothing 3 dtk, sensitivitas default 3 dB,
  radius lokal 5 dtk, radius prominence 30 dtk, gabung lembah datar di
  tengah, ambil terdalam dulu dengan jarak min; bagi rata jumlah default 20,
  per menit default 5; timestamp manual; tanpa potong salin utuh.
- Kotlin (platform channel): SAF picker, metadata (MediaMetadataRetriever),
  decode MediaExtractor/MediaCodec streaming. Analisis: RMS dB per jendela
  1 detik dihitung native, dikirim ke Dart sebagai daftar angka kecil
  (mix 2 jam = 7200 angka), bukan PCM mentah.
- Export: per segmen, seek extractor, decode PCM streaming, encode MP3
  192k via LAME (JNI/CMake, source resmi LAME 3.100 diambil FetchContent
  saat build, lisensi LGPL dicantumkan di README). Tulis via MediaStore
  ke Music/AudioSplitter (tanpa izin storage luas). Progress per lagu +
  persen keseluruhan lewat EventChannel, bisa dibatalkan (flag dicek di
  loop decode/encode, file parsial dihapus, tidak ada proses yatim karena
  semua in-process).
- Tanpa potong: salin stream file asli ke MediaStore, nama boleh diedit,
  ekstensi asli dipertahankan.

## Pilihan encoder

LAME dibundel, bukan ffmpeg-kit (dihentikan pengembangnya) dan bukan fork
ffmpeg (APK jauh lebih besar, permukaan dependensi lebih luas). LAME hanya
encoder MP3, kecil, dan decode sudah ditangani decoder bawaan Android.

## Batas v1

Tanpa download YouTube, tanpa preview audio, tanpa pecah-ulang segmen.
Signing debug key; keystore rilis via GitHub Secrets disiapkan jalurnya.
