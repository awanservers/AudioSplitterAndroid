import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../logic/detection.dart';
import '../logic/segments.dart';
import '../logic/timeparse.dart';
import '../native/audio_bridge.dart';
import 'theme.dart';

const String kAppVersion = 'v0.1.0';

class AudioSplitterApp extends StatelessWidget {
  const AudioSplitterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AudioSplitter',
      debugShowCheckedModeBanner: false,
      theme: buildSatsetTheme(),
      home: const WizardPage(),
    );
  }
}

enum SplitMode {
  silence,
  valleys,
  equalCount,
  equalMinutes,
  timestamps,
  whole,
}

const List<DropdownOption<SplitMode>> _modeOptions =
    <DropdownOption<SplitMode>>[
  DropdownOption(SplitMode.silence, 'Otomatis - jeda sunyi'),
  DropdownOption(SplitMode.valleys, 'Otomatis - lembah volume (mix DJ)'),
  DropdownOption(SplitMode.equalCount, 'Bagi rata - jumlah lagu'),
  DropdownOption(SplitMode.equalMinutes, 'Bagi rata - per menit'),
  DropdownOption(SplitMode.timestamps, 'Manual - daftar timestamp'),
  DropdownOption(SplitMode.whole, 'Tanpa potong (satu lagu utuh)'),
];

const List<String> _stepLabels = <String>[
  'Pilih Lagu',
  'Pengaturan',
  'Daftar Hasil',
  'Proses',
];

class WizardPage extends StatefulWidget {
  const WizardPage({super.key, this.bridge});

  final AudioBridge? bridge;

  @override
  State<WizardPage> createState() => _WizardPageState();
}

class _WizardPageState extends State<WizardPage> {
  late final AudioBridge _bridge = widget.bridge ?? AudioBridge();
  StreamSubscription<ProgressEvent>? _progressSub;

  int _step = 0;

  // Langkah 1: file terpilih.
  PickedFile? _picked;
  AudioInfo? _info;
  bool _picking = false;
  String? _pickError;

  // Langkah 2: mode dan parameter preset (sama persis dengan desktop).
  SplitMode _mode = SplitMode.silence;
  double _noiseDb = -35;
  double _minSilenceSec = 1;
  double _minTrackSilenceSec = 30;
  double _sensitivityDb = 3;
  double _minTrackValleySec = 30;
  int _equalCount = 20;
  double _equalMinutes = 5;
  final TextEditingController _timestampController = TextEditingController();
  bool _analyzing = false;
  double _analyzeFraction = 0;
  String? _detectError;
  String? _detectTip;

  // Langkah 3: hasil deteksi.
  List<Segment> _segments = <Segment>[];
  SplitMode? _segmentsMode;
  List<TextEditingController> _nameControllers = <TextEditingController>[];
  final TextEditingController _baseNameController = TextEditingController();

  // Langkah 4: export.
  bool _exporting = false;
  bool _exportDone = false;
  double _exportFraction = 0;
  int _exportCurrent = 0;
  int _exportTotal = 0;
  String _exportCurrentFile = '';
  String? _exportError;
  List<String> _savedFiles = <String>[];
  final List<String> _log = <String>[];

  bool get _isWhole => _segmentsMode == SplitMode.whole;
  bool get _busy => _picking || _analyzing || _exporting;

  @override
  void initState() {
    super.initState();
    _progressSub = _bridge.progress.listen(
      _onProgress,
      onError: (Object error) {
        // Error stream progress tidak menghentikan proses utama.
      },
    );
  }

  @override
  void dispose() {
    _progressSub?.cancel();
    _timestampController.dispose();
    _baseNameController.dispose();
    for (final controller in _nameControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------------
  // Helper umum
  // ---------------------------------------------------------------------

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  String _friendlyError(Object error) {
    if (error is PlatformException) {
      final message = error.message?.trim() ?? '';
      if (error.code == 'cancelled' || error.code == 'canceled') {
        return 'Proses dibatalkan.';
      }
      if (message.isNotEmpty) return message;
      return 'Terjadi kesalahan di sisi Android (${error.code}).';
    }
    if (error is FormatException) {
      return 'Format tidak dikenali: ${error.message}';
    }
    if (error is ArgumentError) {
      return 'Pengaturan tidak valid: ${error.message}';
    }
    return 'Terjadi kesalahan: $error';
  }

  bool _isCancelled(Object error) {
    return error is PlatformException &&
        (error.code == 'cancelled' || error.code == 'canceled');
  }

  String _formatSizeMb(int bytes) {
    if (bytes <= 0) return '-';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(mb >= 100 ? 0 : 1)} MB';
  }

  String _originalExtension() {
    final name = _info?.name ?? _picked?.name ?? '';
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot);
  }

  String _originalBaseName() {
    final name = _info?.name ?? _picked?.name ?? '';
    final ext = _originalExtension();
    if (ext.isEmpty) return name;
    return name.substring(0, name.length - ext.length);
  }

  String _wholeFileName() {
    final typed = _segments.isEmpty ? '' : _segments.first.name.trim();
    final base = typed.isEmpty ? _originalBaseName() : typed;
    return '${safeFilename(base)}${_originalExtension()}';
  }

  String _previewFileName(int position) {
    if (_isWhole) return _wholeFileName();
    return fileNameFor(_segments[position], 'mp3');
  }

  List<String> _exportFileNames() {
    if (_isWhole) return <String>[_wholeFileName()];
    return <String>[
      for (final segment in _segments) fileNameFor(segment, 'mp3'),
    ];
  }

  void _renumberSegments() {
    for (var i = 0; i < _segments.length; i++) {
      _segments[i].index = i + 1;
    }
  }

  void _resetExportState() {
    _exporting = false;
    _exportDone = false;
    _exportFraction = 0;
    _exportCurrent = 0;
    _exportTotal = 0;
    _exportCurrentFile = '';
    _exportError = null;
    _savedFiles = <String>[];
    _log.clear();
  }

  void _addLog(String message) {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    _log.add(
      '[${two(now.hour)}:${two(now.minute)}:${two(now.second)}] $message',
    );
  }

  void _onProgress(ProgressEvent event) {
    if (!mounted) return;
    if (event.type == 'analyze' && _analyzing) {
      setState(() => _analyzeFraction = event.fraction);
    } else if (event.type == 'export' && _exporting) {
      setState(() {
        _exportFraction = event.fraction;
        if (event.totalSegments > 0) _exportTotal = event.totalSegments;
        if (event.segmentIndex > 0) _exportCurrent = event.segmentIndex;
        if (event.currentFileName.isNotEmpty &&
            event.currentFileName != _exportCurrentFile) {
          _exportCurrentFile = event.currentFileName;
          _addLog('Menulis ${event.currentFileName}');
        }
      });
    }
  }

  // ---------------------------------------------------------------------
  // Langkah 1: pilih file
  // ---------------------------------------------------------------------

  Future<void> _pickFile() async {
    setState(() {
      _picking = true;
      _pickError = null;
    });
    try {
      final picked = await _bridge.pickAudioFile();
      if (picked == null) {
        // User membatalkan pemilih file, bukan error.
        if (mounted) setState(() => _picking = false);
        return;
      }
      final info = await _bridge.getAudioInfo(picked.uri);
      if (!mounted) return;
      setState(() {
        _picked = picked;
        _info = info;
        _picking = false;
        // File baru: hasil deteksi dan export lama tidak berlaku lagi.
        _segments = <Segment>[];
        _segmentsMode = null;
        _detectError = null;
        _detectTip = null;
        _resetExportState();
        _replaceNameControllers(<String>[]);
      });
      if (info.durationSec <= 0) {
        _showSnack('Durasi lagu tidak terbaca. Coba file lain.');
      }
    } catch (error) {
      if (!mounted) return;
      final message = _friendlyError(error);
      setState(() {
        _picking = false;
        _pickError = message;
      });
      _showSnack(message);
    }
  }

  // ---------------------------------------------------------------------
  // Langkah 2: deteksi potongan
  // ---------------------------------------------------------------------

  void _replaceNameControllers(List<String> names) {
    for (final controller in _nameControllers) {
      controller.dispose();
    }
    _nameControllers = names
        .map((name) => TextEditingController(text: name))
        .toList();
  }

  /// Ambil judul dari baris timestamp format `00:00 - Judul Lagu`.
  ///
  /// Kunci map adalah waktu mulai dalam detik, supaya judul bisa
  /// dipasangkan ke segmen yang mulai di waktu yang sama.
  Map<double, String> _timestampTitles(String text) {
    final titles = <double, String>{};
    for (final rawLine in text.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final dash = line.indexOf(' - ');
      if (dash < 0) continue;
      final title = line.substring(dash + 3).trim();
      if (title.isEmpty) continue;
      try {
        titles[parseTimestamp(line.substring(0, dash).trim())] = title;
      } on FormatException {
        // Baris rusak akan dilaporkan parseTimestampList, lewati di sini.
      }
    }
    return titles;
  }

  Future<void> _detect() async {
    final info = _info;
    if (info == null) {
      _showSnack('Pilih file lagu dulu di langkah 1.');
      setState(() => _step = 0);
      return;
    }
    if (info.durationSec <= 0) {
      setState(() {
        _detectError =
            'Durasi lagu tidak terbaca, jadi potongan tidak bisa dihitung. '
            'Coba file lain.';
      });
      return;
    }
    final needsAnalysis =
        _mode == SplitMode.silence || _mode == SplitMode.valleys;
    setState(() {
      _detectError = null;
      _detectTip = null;
      _analyzing = needsAnalysis;
      _analyzeFraction = 0;
    });
    // Tangkap pengaturan sekarang, supaya perubahan dropdown di tengah
    // analisis tidak mengubah hasil yang sedang dihitung.
    final mode = _mode;
    final noiseDb = _noiseDb;
    final minSilenceSec = _minSilenceSec;
    final minTrackSilenceSec = _minTrackSilenceSec;
    final sensitivityDb = _sensitivityDb;
    final minTrackValleySec = _minTrackValleySec;
    final equalCount = _equalCount;
    final equalMinutes = _equalMinutes;
    try {
      final duration = info.durationSec;
      final List<Segment> segments;
      switch (mode) {
        case SplitMode.silence:
          final rms = await _bridge.analyzeRms(info.uri);
          final silences = detectSilencesFromRms(
            rms,
            windowSec: 1.0,
            noiseDb: noiseDb,
            minDuration: minSilenceSec,
          );
          segments = segmentsFromSilences(
            duration,
            silences,
            minTrackLength: minTrackSilenceSec,
          );
        case SplitMode.valleys:
          final rms = await _bridge.analyzeRms(info.uri);
          final cuts = detectVolumeValleysFromRms(
            rms,
            windowSec: 1.0,
            minTrackLength: minTrackValleySec,
            prominenceDb: sensitivityDb,
          );
          segments = segmentsFromCutPoints(
            duration,
            cuts,
            minTrackLength: minTrackValleySec,
          );
        case SplitMode.equalCount:
          segments = segmentsEqualCount(duration, equalCount);
        case SplitMode.equalMinutes:
          segments = segmentsEqualMinutes(duration, equalMinutes);
        case SplitMode.timestamps:
          final stamps = parseTimestampList(_timestampController.text);
          if (stamps.isEmpty) {
            throw const FormatException(
              'Isi daftar timestamp dulu, satu waktu per baris. '
              'Contoh: 03:45',
            );
          }
          segments = segmentsFromTimestamps(duration, stamps);
          final titles = _timestampTitles(_timestampController.text);
          for (final segment in segments) {
            final title = titles[segment.start];
            if (title != null) segment.name = title;
          }
        case SplitMode.whole:
          segments = segmentsWhole(duration, name: _originalBaseName());
      }
      if (!mounted) return;
      if (segments.isEmpty) {
        setState(() {
          _analyzing = false;
          _detectError =
              'Tidak ada potongan yang ketemu. Coba ubah pengaturan, '
              'misalnya ambang lebih sensitif atau durasi lagu minimum '
              'lebih kecil.';
        });
        return;
      }
      for (var i = 0; i < segments.length; i++) {
        segments[i].index = i + 1;
        if (segments[i].name.trim().isEmpty && mode != SplitMode.whole) {
          segments[i].name = 'Lagu ${i + 1}';
        }
      }
      setState(() {
        _analyzing = false;
        _segments = segments;
        _segmentsMode = mode;
        _replaceNameControllers(
          segments.map((segment) => segment.name).toList(),
        );
        _resetExportState();
        if (segments.length == 1 && mode != SplitMode.whole) {
          _detectTip =
              'Hasilnya cuma 1 lagu, artinya tidak ada titik potong yang '
              'ketemu. Kamu tetap bisa lanjut, atau kembali dan coba '
              'pengaturan lain: ambang lebih sensitif, durasi lagu '
              'minimum lebih kecil, atau mode lembah volume untuk mix DJ.';
        }
        _step = 2;
      });
    } catch (error) {
      if (!mounted) return;
      final message = _isCancelled(error)
          ? 'Analisis dibatalkan. Kamu bisa coba lagi.'
          : _friendlyError(error);
      setState(() {
        _analyzing = false;
        _detectError = message;
      });
      _showSnack(message);
    }
  }

  Future<void> _cancelAnalyze() async {
    try {
      await _bridge.cancel();
    } catch (error) {
      _showSnack(_friendlyError(error));
    }
  }

  // ---------------------------------------------------------------------
  // Langkah 3: edit daftar hasil
  // ---------------------------------------------------------------------

  void _deleteSegment(int position) {
    setState(() {
      _segments.removeAt(position);
      _nameControllers.removeAt(position).dispose();
      _renumberSegments();
      _resetExportState();
    });
  }

  void _applyBaseName() {
    final base = _baseNameController.text.trim();
    if (base.isEmpty) {
      _showSnack('Isi nama dasar dulu, misalnya nama mix atau artisnya.');
      return;
    }
    setState(() {
      for (var i = 0; i < _segments.length; i++) {
        final name = _isWhole ? base : '$base ${i + 1}';
        _segments[i].name = name;
        _nameControllers[i].text = name;
      }
      _resetExportState();
    });
    _showSnack('Nama semua lagu sudah diganti.');
  }

  // ---------------------------------------------------------------------
  // Langkah 4: export
  // ---------------------------------------------------------------------

  Future<void> _startExport() async {
    final info = _info;
    if (info == null || _segments.isEmpty) {
      _showSnack('Belum ada lagu yang siap di-export.');
      return;
    }
    final fileNames = _exportFileNames();
    setState(() {
      _resetExportState();
      _exporting = true;
      _exportCurrent = 1;
      _exportTotal = _segments.length;
      _addLog(
        _isWhole
            ? 'Mulai menyalin file utuh ke Music/AudioSplitter'
            : 'Mulai export ${_segments.length} lagu ke '
                'Music/AudioSplitter (MP3 192 kbps)',
      );
    });
    try {
      final result = await _bridge.exportSegments(
        uri: info.uri,
        segments: _segments,
        fileNames: fileNames,
        bitrateKbps: 192,
        copyWhole: _isWhole,
        wholeFileName: _isWhole ? fileNames.first : null,
      );
      if (!mounted) return;
      final saved =
          result.savedFileNames.isEmpty ? fileNames : result.savedFileNames;
      setState(() {
        _exporting = false;
        _exportDone = true;
        _exportFraction = 1;
        _exportCurrent = _exportTotal;
        _savedFiles = saved;
        _addLog('Selesai. ${saved.length} file tersimpan.');
      });
      _showSnack('Export selesai. File ada di Music/AudioSplitter.');
    } catch (error) {
      if (!mounted) return;
      final message = _isCancelled(error)
          ? 'Export dibatalkan. File yang belum selesai tidak disimpan. '
              'Kamu bisa mulai lagi kapan saja.'
          : 'Export gagal: ${_friendlyError(error)}';
      setState(() {
        _exporting = false;
        _exportError = message;
        _addLog(message);
      });
      _showSnack(message);
    }
  }

  Future<void> _cancelExport() async {
    setState(() => _addLog('Membatalkan export...'));
    try {
      await _bridge.cancel();
    } catch (error) {
      _showSnack(_friendlyError(error));
    }
  }

  // ---------------------------------------------------------------------
  // Tampilan
  // ---------------------------------------------------------------------

  bool get _canGoNext {
    if (_busy) return false;
    switch (_step) {
      case 0:
        return _info != null && _info!.durationSec > 0;
      case 1:
        return _segments.isNotEmpty;
      case 2:
        return _segments.isNotEmpty;
      default:
        return false;
    }
  }

  void _goNext() {
    if (!_canGoNext) return;
    setState(() {
      _step += 1;
      if (_step == 3 && !_exporting && !_exportDone) {
        _resetExportState();
      }
    });
  }

  void _goBack() {
    if (_step == 0 || _busy) return;
    setState(() => _step -= 1);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: <Widget>[
            Icon(Icons.content_cut, color: SatsetColors.cyan),
            SizedBox(width: 10),
            Text(
              'AudioSplitter',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            SizedBox(width: 8),
            Text(
              kAppVersion,
              style: TextStyle(
                color: SatsetColors.textSecondary,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: <Widget>[
            _buildStepIndicator(),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: _buildCurrentStep(),
              ),
            ),
            _buildBottomBar(),
          ],
        ),
      ),
    );
  }

  Widget _buildStepIndicator() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Row(
        children: <Widget>[
          for (var i = 0; i < _stepLabels.length; i++) ...<Widget>[
            if (i > 0)
              Expanded(
                child: Container(
                  height: 2,
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                  color: i <= _step
                      ? SatsetColors.cyan
                      : SatsetColors.border,
                ),
              ),
            Column(
              children: <Widget>[
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i <= _step
                        ? SatsetColors.cyan
                        : SatsetColors.surfaceLight,
                    border: Border.all(
                      color: i <= _step
                          ? SatsetColors.cyan
                          : SatsetColors.border,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '${i + 1}',
                    style: TextStyle(
                      color: i <= _step
                          ? SatsetColors.background
                          : SatsetColors.textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _stepLabels[i],
                  style: TextStyle(
                    color: i == _step
                        ? SatsetColors.cyan
                        : SatsetColors.textSecondary,
                    fontSize: 11,
                    fontWeight:
                        i == _step ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBottomBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      decoration: const BoxDecoration(
        color: SatsetColors.background,
        border: Border(top: BorderSide(color: SatsetColors.border)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: SecondaryButton(
              label: 'Kembali',
              icon: Icons.arrow_back,
              onPressed: (_step > 0 && !_busy) ? _goBack : null,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: GradientButton(
              label: 'Lanjut',
              icon: Icons.arrow_forward,
              onPressed: _canGoNext ? _goNext : null,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCurrentStep() {
    switch (_step) {
      case 0:
        return _buildStep1();
      case 1:
        return _buildStep2();
      case 2:
        return _buildStep3();
      default:
        return _buildStep4();
    }
  }

  Widget _stepTitle(String title, String subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          title,
          style: const TextStyle(
            color: SatsetColors.textPrimary,
            fontSize: 22,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          subtitle,
          style: const TextStyle(
            color: SatsetColors.textSecondary,
            fontSize: 14,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 18),
      ],
    );
  }

  // --- Langkah 1 -------------------------------------------------------

  Widget _buildStep1() {
    final info = _info;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _stepTitle(
          'Pilih Lagu',
          'Pilih file mix atau lagu panjang yang mau dipotong jadi '
              'lagu satuan.',
        ),
        GradientButton(
          label: _picking ? 'Membuka pemilih file...' : 'Pilih File Mix',
          icon: Icons.folder_open,
          onPressed: _picking ? null : _pickFile,
        ),
        const SizedBox(height: 18),
        if (_pickError != null) ...<Widget>[
          MessageBox(message: _pickError!),
          const SizedBox(height: 18),
        ],
        if (info == null)
          const SectionCard(
            child: Column(
              children: <Widget>[
                Icon(
                  Icons.library_music_outlined,
                  size: 44,
                  color: SatsetColors.textSecondary,
                ),
                SizedBox(height: 12),
                Text(
                  'Belum ada file dipilih',
                  style: TextStyle(
                    color: SatsetColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'Ketuk tombol Pilih File Mix di atas. Format yang '
                  'umumnya didukung: MP3, M4A, AAC, WAV, FLAC, OGG.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: SatsetColors.textSecondary,
                    fontSize: 14,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          )
        else
          SectionCard(
            title: 'Info lagu',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                InfoRow(
                  label: 'Judul',
                  value: (info.title != null && info.title!.isNotEmpty)
                      ? info.title!
                      : info.name,
                ),
                if (info.name.isNotEmpty &&
                    info.title != null &&
                    info.title!.isNotEmpty)
                  InfoRow(label: 'Nama file', value: info.name),
                if (info.artist != null)
                  InfoRow(label: 'Artis', value: info.artist!),
                if (info.album != null)
                  InfoRow(label: 'Album', value: info.album!),
                InfoRow(
                  label: 'Durasi',
                  value: formatTime(info.durationSec),
                ),
                InfoRow(
                  label: 'Format',
                  value: info.format ?? info.mimeType ?? '-',
                ),
                InfoRow(
                  label: 'Ukuran',
                  value: _formatSizeMb(
                    info.sizeBytes > 0
                        ? info.sizeBytes
                        : (_picked?.sizeBytes ?? 0),
                  ),
                ),
                if (info.sampleRateHz != null)
                  InfoRow(
                    label: 'Sample rate',
                    value: '${info.sampleRateHz} Hz',
                  ),
                if (info.channels != null)
                  InfoRow(
                    label: 'Channel',
                    value: info.channels == 1
                        ? 'Mono (1)'
                        : info.channels == 2
                            ? 'Stereo (2)'
                            : '${info.channels}',
                  ),
                if (info.bitrateKbps != null)
                  InfoRow(
                    label: 'Bitrate',
                    value: '${info.bitrateKbps} kbps',
                  ),
              ],
            ),
          ),
      ],
    );
  }

  // --- Langkah 2 -------------------------------------------------------

  List<DropdownOption<double>> get _minTrackOptions =>
      const <DropdownOption<double>>[
        DropdownOption(15, '15 detik'),
        DropdownOption(30, '30 detik'),
        DropdownOption(60, '1 menit'),
        DropdownOption(90, '1,5 menit'),
      ];

  Widget _buildStep2() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _stepTitle(
          'Pengaturan',
          'Pilih cara memotong, lalu ketuk Deteksi Potongan. Hasilnya '
              'bisa kamu periksa dan ubah di langkah berikutnya.',
        ),
        LabeledDropdown<SplitMode>(
          label: 'Mode potong',
          value: _mode,
          options: _modeOptions,
          onChanged: _analyzing
              ? null
              : (mode) => setState(() {
                    _mode = mode;
                    _detectError = null;
                  }),
        ),
        const SizedBox(height: 18),
        _buildModeParameters(),
        const SizedBox(height: 22),
        if (_analyzing) ...<Widget>[
          _progressBlock(
            fraction: _analyzeFraction,
            label: 'Menganalisis audio...',
          ),
          const SizedBox(height: 14),
          SecondaryButton(
            label: 'Batal',
            icon: Icons.close,
            danger: true,
            onPressed: _cancelAnalyze,
          ),
          const SizedBox(height: 18),
        ],
        if (_detectError != null) ...<Widget>[
          MessageBox(message: _detectError!),
          const SizedBox(height: 18),
        ],
        GradientButton(
          label: 'Deteksi Potongan',
          icon: Icons.content_cut,
          onPressed: _analyzing ? null : _detect,
        ),
      ],
    );
  }

  Widget _buildModeParameters() {
    switch (_mode) {
      case SplitMode.silence:
        return SectionCard(
          title: 'Pengaturan jeda sunyi',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Text(
                'Cocok untuk mix yang antar lagunya ada jeda hening. '
                'Potongan ditaruh di tengah jeda.',
                style: TextStyle(
                  color: SatsetColors.textSecondary,
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              LabeledDropdown<double>(
                label: 'Ambang sunyi',
                value: _noiseDb,
                options: const <DropdownOption<double>>[
                  DropdownOption(-25, '-25 dB (ketat)'),
                  DropdownOption(-30, '-30 dB'),
                  DropdownOption(-35, '-35 dB'),
                  DropdownOption(-40, '-40 dB'),
                  DropdownOption(-45, '-45 dB (sensitif)'),
                ],
                onChanged: (value) => setState(() => _noiseDb = value),
              ),
              const SizedBox(height: 14),
              LabeledDropdown<double>(
                label: 'Jeda sunyi minimum',
                value: _minSilenceSec,
                options: const <DropdownOption<double>>[
                  DropdownOption(0.5, '0,5 detik'),
                  DropdownOption(1, '1 detik'),
                  DropdownOption(1.5, '1,5 detik'),
                  DropdownOption(2, '2 detik'),
                ],
                onChanged: (value) =>
                    setState(() => _minSilenceSec = value),
              ),
              const SizedBox(height: 14),
              LabeledDropdown<double>(
                label: 'Durasi lagu minimum',
                value: _minTrackSilenceSec,
                options: _minTrackOptions,
                onChanged: (value) =>
                    setState(() => _minTrackSilenceSec = value),
              ),
            ],
          ),
        );
      case SplitMode.valleys:
        return SectionCard(
          title: 'Pengaturan lembah volume',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Text(
                'Cocok untuk mix DJ tanpa jeda hening. Titik potong '
                'dicari di bagian paling pelan di antara lagu.',
                style: TextStyle(
                  color: SatsetColors.textSecondary,
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              LabeledDropdown<double>(
                label: 'Sensitivitas',
                value: _sensitivityDb,
                options: const <DropdownOption<double>>[
                  DropdownOption(2, 'Tinggi (2 dB)'),
                  DropdownOption(3, 'Sedang (3 dB)'),
                  DropdownOption(5, 'Rendah (5 dB)'),
                ],
                onChanged: (value) =>
                    setState(() => _sensitivityDb = value),
              ),
              const SizedBox(height: 14),
              LabeledDropdown<double>(
                label: 'Durasi lagu minimum',
                value: _minTrackValleySec,
                options: _minTrackOptions,
                onChanged: (value) =>
                    setState(() => _minTrackValleySec = value),
              ),
            ],
          ),
        );
      case SplitMode.equalCount:
        return SectionCard(
          title: 'Bagi rata jumlah lagu',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Text(
                'File dibagi jadi sejumlah bagian yang sama panjang.',
                style: TextStyle(
                  color: SatsetColors.textSecondary,
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              LabeledDropdown<int>(
                label: 'Jumlah lagu',
                value: _equalCount,
                options: const <DropdownOption<int>>[
                  DropdownOption(10, '10 lagu'),
                  DropdownOption(15, '15 lagu'),
                  DropdownOption(20, '20 lagu'),
                  DropdownOption(25, '25 lagu'),
                  DropdownOption(30, '30 lagu'),
                  DropdownOption(40, '40 lagu'),
                ],
                onChanged: (value) => setState(() => _equalCount = value),
              ),
            ],
          ),
        );
      case SplitMode.equalMinutes:
        return SectionCard(
          title: 'Bagi rata per menit',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Text(
                'File dibagi per durasi tertentu. Bagian terakhir '
                'menampung sisa kalau durasi tidak habis dibagi.',
                style: TextStyle(
                  color: SatsetColors.textSecondary,
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              LabeledDropdown<double>(
                label: 'Durasi per lagu',
                value: _equalMinutes,
                options: const <DropdownOption<double>>[
                  DropdownOption(3, '3 menit'),
                  DropdownOption(4, '4 menit'),
                  DropdownOption(5, '5 menit'),
                  DropdownOption(6, '6 menit'),
                  DropdownOption(10, '10 menit'),
                ],
                onChanged: (value) =>
                    setState(() => _equalMinutes = value),
              ),
            ],
          ),
        );
      case SplitMode.timestamps:
        return SectionCard(
          title: 'Daftar timestamp',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Text(
                'Satu waktu mulai lagu per baris. Judul setelah tanda '
                'hubung langsung jadi nama lagu.',
                style: TextStyle(
                  color: SatsetColors.textSecondary,
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _timestampController,
                minLines: 6,
                maxLines: 12,
                keyboardType: TextInputType.multiline,
                style: const TextStyle(
                  color: SatsetColors.textPrimary,
                  fontSize: 15,
                  height: 1.5,
                ),
                decoration: const InputDecoration(
                  labelText: 'Timestamp',
                  hintText: '00:00 - Lagu Pertama\n'
                      '03:45 - Lagu Kedua\n'
                      '07:20 - Lagu Ketiga',
                  alignLabelWithHint: true,
                ),
              ),
            ],
          ),
        );
      case SplitMode.whole:
        return const SectionCard(
          title: 'Tanpa potong',
          child: Text(
            'File disalin utuh apa adanya ke Music/AudioSplitter, '
            'tanpa dipotong dan tanpa diubah kualitasnya. Format dan '
            'ekstensi asli dipertahankan. Nama file masih bisa kamu '
            'ubah di langkah berikutnya.',
            style: TextStyle(
              color: SatsetColors.textSecondary,
              fontSize: 14,
              height: 1.5,
            ),
          ),
        );
    }
  }

  Widget _progressBlock({
    required double fraction,
    required String label,
  }) {
    final percent = (fraction.clamp(0.0, 1.0) * 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: SatsetColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              '$percent%',
              style: const TextStyle(
                color: SatsetColors.cyan,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(kRadius),
          child: LinearProgressIndicator(
            value: fraction.clamp(0.0, 1.0).toDouble(),
            minHeight: 10,
          ),
        ),
      ],
    );
  }

  // --- Langkah 3 -------------------------------------------------------

  Widget _buildStep3() {
    if (_segments.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _stepTitle(
            'Daftar Hasil',
            'Belum ada hasil deteksi. Kembali ke langkah Pengaturan '
                'lalu ketuk Deteksi Potongan.',
          ),
          SecondaryButton(
            label: 'Kembali ke Pengaturan',
            icon: Icons.arrow_back,
            onPressed: () => setState(() => _step = 1),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _stepTitle(
          'Daftar Hasil',
          _isWhole
              ? 'Satu file utuh siap disimpan. Nama file boleh diubah.'
              : 'Periksa daftar lagu. Nama tiap lagu bisa diubah, lagu '
                  'yang tidak perlu bisa dihapus.',
        ),
        if (_detectTip != null) ...<Widget>[
          MessageBox(message: _detectTip!, isError: false),
          const SizedBox(height: 18),
        ],
        SectionCard(
          title: 'Ringkasan',
          child: Column(
            children: <Widget>[
              InfoRow(label: 'Jumlah lagu', value: '${_segments.length}'),
              const InfoRow(
                label: 'Lokasi hasil',
                value: 'Music/AudioSplitter',
              ),
              InfoRow(
                label: 'Format hasil',
                value: _isWhole
                    ? 'File asli, tanpa diubah'
                    : 'MP3 192 kbps',
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        if (!_isWhole) ...<Widget>[
          SectionCard(
            title: 'Nama dasar (opsional)',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Text(
                  'Isi sekali, semua lagu dinamai berurutan. Contoh isi '
                  '"Deep House Mix" jadi Deep House Mix 1, Deep House '
                  'Mix 2, dan seterusnya.',
                  style: TextStyle(
                    color: SatsetColors.textSecondary,
                    fontSize: 14,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _baseNameController,
                  style: const TextStyle(color: SatsetColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Nama dasar',
                    hintText: 'Contoh: Deep House Mix',
                  ),
                ),
                const SizedBox(height: 14),
                SecondaryButton(
                  label: 'Terapkan ke Semua Lagu',
                  icon: Icons.drive_file_rename_outline,
                  onPressed: _applyBaseName,
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
        ],
        for (var i = 0; i < _segments.length; i++) ...<Widget>[
          _buildSegmentCard(i),
          if (i < _segments.length - 1) const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildSegmentCard(int position) {
    final segment = _segments[position];
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: SatsetColors.surfaceLight,
                  borderRadius: BorderRadius.circular(kRadius),
                  border: Border.all(color: SatsetColors.border),
                ),
                alignment: Alignment.center,
                child: Text(
                  '${position + 1}',
                  style: const TextStyle(
                    color: SatsetColors.cyan,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '${formatTime(segment.start)} sampai '
                  '${formatTime(segment.end)}  '
                  '(${formatTime(segment.duration)})',
                  style: const TextStyle(
                    color: SatsetColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (!_isWhole)
                IconButton(
                  tooltip: 'Hapus lagu ini',
                  icon: const Icon(
                    Icons.delete_outline,
                    color: SatsetColors.danger,
                  ),
                  onPressed: _segments.length <= 1
                      ? null
                      : () => _deleteSegment(position),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _nameControllers[position],
            style: const TextStyle(color: SatsetColors.textPrimary),
            decoration: InputDecoration(
              labelText: _isWhole ? 'Nama file' : 'Nama lagu',
              hintText: _isWhole ? _originalBaseName() : 'Lagu ${position + 1}',
            ),
            onChanged: (value) {
              setState(() {
                segment.name = value;
                _resetExportState();
              });
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              const Icon(
                Icons.audio_file_outlined,
                size: 18,
                color: SatsetColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _previewFileName(position),
                  style: const TextStyle(
                    color: SatsetColors.cyan,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // --- Langkah 4 -------------------------------------------------------

  Widget _buildStep4() {
    final showProgress = _exporting || _exportDone;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _stepTitle(
          'Proses',
          _isWhole
              ? 'Siap menyalin 1 file utuh ke Music/AudioSplitter.'
              : 'Siap export ${_segments.length} lagu ke '
                  'Music/AudioSplitter sebagai MP3 192 kbps.',
        ),
        SectionCard(
          title: 'Ringkasan export',
          child: Column(
            children: <Widget>[
              InfoRow(label: 'Jumlah lagu', value: '${_segments.length}'),
              const InfoRow(
                label: 'Lokasi hasil',
                value: 'Music/AudioSplitter',
              ),
              InfoRow(
                label: 'Format hasil',
                value: _isWhole
                    ? 'File asli, tanpa diubah'
                    : 'MP3 192 kbps',
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        if (_exportError != null) ...<Widget>[
          MessageBox(message: _exportError!),
          const SizedBox(height: 18),
        ],
        if (_exportDone) ...<Widget>[
          Container(
            decoration: BoxDecoration(
              color: SatsetColors.surface,
              borderRadius: BorderRadius.circular(kRadius),
              border: Border.all(color: SatsetColors.success),
            ),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Icon(
                      Icons.check_circle_outline,
                      color: SatsetColors.success,
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Export selesai',
                        style: TextStyle(
                          color: SatsetColors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '${_savedFiles.length} file tersimpan di '
                  'Music/AudioSplitter:',
                  style: const TextStyle(
                    color: SatsetColors.textSecondary,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                for (final name in _savedFiles)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      name,
                      style: const TextStyle(
                        color: SatsetColors.cyan,
                        fontSize: 14,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
        ],
        if (showProgress) ...<Widget>[
          _progressBlock(
            fraction: _exportFraction,
            label: _exportDone
                ? 'Selesai'
                : 'Lagu $_exportCurrent dari $_exportTotal',
          ),
          if (_exporting && _exportCurrentFile.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              _exportCurrentFile,
              style: const TextStyle(
                color: SatsetColors.textSecondary,
                fontSize: 14,
              ),
            ),
          ],
          const SizedBox(height: 18),
        ],
        if (_exporting)
          SecondaryButton(
            label: 'Batalkan Export',
            icon: Icons.close,
            danger: true,
            onPressed: _cancelExport,
          )
        else
          GradientButton(
            label: _exportDone ? 'Export Lagi' : 'Mulai Export',
            icon: Icons.play_arrow,
            onPressed: _segments.isEmpty ? null : _startExport,
          ),
        if (_log.isNotEmpty) ...<Widget>[
          const SizedBox(height: 20),
          const Text(
            'Log proses',
            style: TextStyle(
              color: SatsetColors.textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: SatsetColors.logBackground,
              borderRadius: BorderRadius.circular(kRadius),
              border: Border.all(color: SatsetColors.border),
            ),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (final line in _log)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      line,
                      style: const TextStyle(
                        color: SatsetColors.cyan,
                        fontSize: 13,
                        fontFamily: 'monospace',
                        height: 1.4,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
