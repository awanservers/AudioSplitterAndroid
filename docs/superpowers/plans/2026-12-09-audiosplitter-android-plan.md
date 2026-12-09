# AudioSplitter Android v1 Implementation Plan

**Goal:** APK Flutter v0.1.0 yang memotong mix jadi MP3 192k di HP.
**Architecture:** Dart UI+logika, Kotlin MediaCodec decode/RMS/MediaStore,
LAME JNI untuk encode MP3. Spec: ../specs/2026-12-09-audiosplitter-android-design.md
**Tech Stack:** Flutter stable, Dart, Kotlin, CMake/NDK, GitHub Actions.

## Global Constraints

- minSdk 29, package com.awanservers.audiosplitter, versi 0.1.0+1.
- Tema #0e1015 / cyan #22d3ee / gradasi teal ke ungu, UI bahasa Indonesia.
- Default desktop persis: sunyi -35dB/1dtk/30dtk, lembah 3dB/30dtk,
  bagi rata 20 lagu / 5 menit, MP3 192k, hasil Music/AudioSplitter.

## Tasks

- [ ] Scaffold flutter create (android saja), pubspec, analysis_options.
- [ ] lib/logic: segments, detection, timeparse + tes Dart sintetis.
- [ ] lib/native/audio_bridge.dart: kontrak MethodChannel/EventChannel.
- [ ] lib/ui + main.dart: wizard 4 langkah, state, log, progress, batal.
- [ ] android Kotlin: SAF, metadata, RMS, export LAME, MediaStore, cancel.
- [ ] CMake FetchContent LAME 3.100 + JNI encoder streaming.
- [ ] flutter analyze + flutter test lokal.
- [ ] Workflow CI: test, build APK arm64 release, rename, artifact+Release.
- [ ] Push repo awanservers/AudioSplitterAndroid, tag v0.1.0, pantau CI,
      verifikasi URL APK. Update MEMORY.md.
