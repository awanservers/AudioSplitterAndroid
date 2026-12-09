import 'dart:async';

import 'package:flutter/services.dart';

import '../logic/segments.dart';

/// File yang dipilih user lewat pemilih file Android (SAF).
class PickedFile {
  const PickedFile({
    required this.uri,
    required this.name,
    required this.sizeBytes,
    this.mimeType,
  });

  final String uri;
  final String name;
  final int sizeBytes;
  final String? mimeType;

  factory PickedFile.fromMap(Map<dynamic, dynamic> map) {
    return PickedFile(
      uri: _asString(map['uri']),
      name: _asString(map['name']),
      sizeBytes: _asInt(map['sizeBytes']),
      mimeType: _asNullableString(map['mimeType']),
    );
  }
}

/// Metadata audio dari sisi native (MediaMetadataRetriever).
///
/// Field yang mungkin tidak tersedia di file dibuat nullable supaya UI
/// bisa menyembunyikannya, bukan menampilkan angka 0 yang menyesatkan.
class AudioInfo {
  const AudioInfo({
    required this.uri,
    required this.name,
    this.title,
    this.artist,
    this.album,
    required this.durationSec,
    this.format,
    this.mimeType,
    this.sampleRateHz,
    this.channels,
    this.bitrateKbps,
    required this.sizeBytes,
  });

  final String uri;
  final String name;
  final String? title;
  final String? artist;
  final String? album;
  final double durationSec;
  final String? format;
  final String? mimeType;
  final int? sampleRateHz;
  final int? channels;
  final int? bitrateKbps;
  final int sizeBytes;

  factory AudioInfo.fromMap(Map<dynamic, dynamic> map, {String? fallbackUri}) {
    return AudioInfo(
      uri: _asString(map['uri'], fallback: fallbackUri ?? ''),
      name: _asString(map['name']),
      title: _asNullableString(map['title']),
      artist: _asNullableString(map['artist']),
      album: _asNullableString(map['album']),
      durationSec: _asDouble(map['durationSec']),
      format: _asNullableString(map['format']),
      mimeType: _asNullableString(map['mimeType']),
      sampleRateHz: _asNullableInt(map['sampleRateHz']),
      channels: _asNullableInt(map['channels']),
      bitrateKbps: _asNullableInt(map['bitrateKbps']),
      sizeBytes: _asInt(map['sizeBytes']),
    );
  }
}

/// Hasil export: nama file yang benar-benar tersimpan di MediaStore.
class ExportResult {
  const ExportResult({required this.savedFileNames});

  final List<String> savedFileNames;

  factory ExportResult.fromDynamic(dynamic value) {
    if (value is Map) {
      final raw = value['saved'] ?? value['savedFileNames'];
      if (raw is List) {
        return ExportResult(
          savedFileNames: raw.map((e) => e.toString()).toList(),
        );
      }
      return const ExportResult(savedFileNames: <String>[]);
    }
    if (value is List) {
      return ExportResult(
        savedFileNames: value.map((e) => e.toString()).toList(),
      );
    }
    return const ExportResult(savedFileNames: <String>[]);
  }
}

/// Event progress dari EventChannel native.
///
/// [type] adalah 'analyze' saat analisis RMS berjalan dan 'export' saat
/// export berjalan. [fraction] selalu 0.0 sampai 1.0.
class ProgressEvent {
  const ProgressEvent({
    required this.type,
    required this.fraction,
    required this.segmentIndex,
    required this.totalSegments,
    required this.currentFileName,
  });

  final String type;
  final double fraction;
  final int segmentIndex;
  final int totalSegments;
  final String currentFileName;

  factory ProgressEvent.fromMap(Map<dynamic, dynamic> map) {
    return ProgressEvent(
      type: _asString(map['type']),
      fraction: _asDouble(map['fraction']).clamp(0.0, 1.0).toDouble(),
      segmentIndex: _asInt(map['segmentIndex']),
      totalSegments: _asInt(map['totalSegments']),
      currentFileName: _asString(map['currentFileName']),
    );
  }
}

/// Jembatan Dart ke kode native Android (Kotlin).
///
/// Semua pemanggilan lewat MethodChannel, progress lewat EventChannel.
/// Error dari native diteruskan sebagai [PlatformException] supaya UI
/// bisa menampilkan pesan yang jujur ke user.
class AudioBridge {
  AudioBridge({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
  })  : _methodChannel = methodChannel ??
            const MethodChannel('com.awanservers.audiosplitter/audio'),
        _eventChannel = eventChannel ??
            const EventChannel('com.awanservers.audiosplitter/progress');

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;

  Stream<ProgressEvent>? _progressStream;

  /// Stream progress analisis dan export dari native.
  Stream<ProgressEvent> get progress {
    return _progressStream ??= _eventChannel
        .receiveBroadcastStream()
        .map((dynamic event) {
          if (event is Map) {
            return ProgressEvent.fromMap(event);
          }
          return const ProgressEvent(
            type: '',
            fraction: 0,
            segmentIndex: 0,
            totalSegments: 0,
            currentFileName: '',
          );
        })
        .asBroadcastStream();
  }

  /// Buka pemilih file audio. Mengembalikan null kalau user membatalkan.
  Future<PickedFile?> pickAudioFile() async {
    final dynamic result =
        await _methodChannel.invokeMethod<dynamic>('pickAudioFile');
    if (result == null) {
      return null;
    }
    if (result is Map) {
      return PickedFile.fromMap(result);
    }
    throw PlatformException(
      code: 'invalid_result',
      message: 'Hasil pemilih file tidak dikenali.',
    );
  }

  /// Ambil metadata audio untuk [uri] hasil [pickAudioFile].
  Future<AudioInfo> getAudioInfo(String uri) async {
    final dynamic result = await _methodChannel.invokeMethod<dynamic>(
      'getAudioInfo',
      <String, dynamic>{'uri': uri},
    );
    if (result is Map) {
      return AudioInfo.fromMap(result, fallbackUri: uri);
    }
    throw PlatformException(
      code: 'invalid_result',
      message: 'Info lagu tidak bisa dibaca.',
    );
  }

  /// Analisis RMS dB per jendela [windowSec] detik.
  ///
  /// Mengembalikan daftar angka dB, satu per jendela. Progress dikirim
  /// lewat [progress] dengan type 'analyze'.
  Future<List<double>> analyzeRms(
    String uri, {
    double windowSec = 1.0,
  }) async {
    final dynamic result = await _methodChannel.invokeMethod<dynamic>(
      'analyzeRms',
      <String, dynamic>{
        'uri': uri,
        'windowSec': windowSec,
      },
    );
    if (result is List) {
      return result.map((dynamic e) => _asDouble(e)).toList();
    }
    if (result is Map) {
      final raw = result['rmsDb'] ?? result['rms'] ?? result['values'];
      if (raw is List) {
        return raw.map((dynamic e) => _asDouble(e)).toList();
      }
    }
    throw PlatformException(
      code: 'invalid_result',
      message: 'Hasil analisis audio tidak dikenali.',
    );
  }

  /// Export [segments] dari file [uri] ke Music/AudioSplitter.
  ///
  /// [fileNames] sejajar dengan [segments] (nama file akhir per lagu).
  /// Kalau [copyWhole] true, file asli disalin utuh tanpa re-encode dan
  /// [wholeFileName] dipakai sebagai nama file hasil.
  Future<ExportResult> exportSegments({
    required String uri,
    required List<Segment> segments,
    required List<String> fileNames,
    int bitrateKbps = 192,
    bool copyWhole = false,
    String? wholeFileName,
  }) async {
    final segmentMaps = <Map<String, dynamic>>[];
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      segmentMaps.add(<String, dynamic>{
        // Nomor urut dari posisi di daftar, supaya tetap benar setelah
        // user menghapus lagu di langkah 3.
        'index': i,
        'startSec': segment.start,
        'endSec': segment.end,
        'fileName': i < fileNames.length ? fileNames[i] : segment.displayName,
      });
    }
    final dynamic result = await _methodChannel.invokeMethod<dynamic>(
      'exportSegments',
      <String, dynamic>{
        'uri': uri,
        'segments': segmentMaps,
        'fileNames': fileNames,
        'bitrateKbps': bitrateKbps,
        'copyWhole': copyWhole,
        'wholeFileName': wholeFileName,
      },
    );
    return ExportResult.fromDynamic(result);
  }

  /// Batalkan analisis atau export yang sedang berjalan.
  Future<void> cancel() async {
    await _methodChannel.invokeMethod<dynamic>('cancel');
  }
}

String _asString(dynamic value, {String fallback = ''}) {
  if (value == null) {
    return fallback;
  }
  final text = value.toString().trim();
  return text.isEmpty ? fallback : text;
}

String? _asNullableString(dynamic value) {
  if (value == null) {
    return null;
  }
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

double _asDouble(dynamic value) {
  if (value is num) {
    return value.toDouble();
  }
  if (value is String) {
    return double.tryParse(value) ?? 0;
  }
  return 0;
}

int _asInt(dynamic value) {
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value) ?? (double.tryParse(value)?.toInt() ?? 0);
  }
  return 0;
}

int? _asNullableInt(dynamic value) {
  if (value == null) {
    return null;
  }
  final parsed = _asInt(value);
  return parsed <= 0 ? null : parsed;
}
