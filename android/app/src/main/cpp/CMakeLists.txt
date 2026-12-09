cmake_minimum_required(VERSION 3.22.1)
project(audiosplitter_native C CXX)

# ---------------------------------------------------------------------------
# LAME 3.100 (LGPL) diambil dari source resmi saat build, tidak di-vendor
# ke repo. URL_HASH diverifikasi dari unduhan nyata tarball resmi
# (sha256sum lame-3.100.tar.gz, 1.524.133 byte).
# ---------------------------------------------------------------------------
include(FetchContent)
FetchContent_Declare(
    lame
    URL https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz
    URL_HASH SHA256=ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e
)
# Tarball LAME tidak punya CMakeLists.txt, jadi MakeAvailable hanya
# mengunduh + mengekstrak (tidak add_subdirectory).
FetchContent_MakeAvailable(lame)

# Source libmp3lame/*.c eksplisit (tanpa vector/xmm_quantize_sub.c yang
# khusus x86 SSE). mpglib_interface.c ikut: tanpa HAVE_MPGLIB isinya
# kosong, jadi aman dan daftar file tetap sama dengan upstream.
add_library(mp3lame STATIC
    ${lame_SOURCE_DIR}/libmp3lame/bitstream.c
    ${lame_SOURCE_DIR}/libmp3lame/encoder.c
    ${lame_SOURCE_DIR}/libmp3lame/fft.c
    ${lame_SOURCE_DIR}/libmp3lame/gain_analysis.c
    ${lame_SOURCE_DIR}/libmp3lame/id3tag.c
    ${lame_SOURCE_DIR}/libmp3lame/lame.c
    ${lame_SOURCE_DIR}/libmp3lame/mpglib_interface.c
    ${lame_SOURCE_DIR}/libmp3lame/newmdct.c
    ${lame_SOURCE_DIR}/libmp3lame/presets.c
    ${lame_SOURCE_DIR}/libmp3lame/psymodel.c
    ${lame_SOURCE_DIR}/libmp3lame/quantize.c
    ${lame_SOURCE_DIR}/libmp3lame/quantize_pvt.c
    ${lame_SOURCE_DIR}/libmp3lame/reservoir.c
    ${lame_SOURCE_DIR}/libmp3lame/set_get.c
    ${lame_SOURCE_DIR}/libmp3lame/tables.c
    ${lame_SOURCE_DIR}/libmp3lame/takehiro.c
    ${lame_SOURCE_DIR}/libmp3lame/util.c
    ${lame_SOURCE_DIR}/libmp3lame/VbrTag.c
    ${lame_SOURCE_DIR}/libmp3lame/vbrquantize.c
    ${lame_SOURCE_DIR}/libmp3lame/version.c
)
target_include_directories(mp3lame
    PUBLIC
        ${lame_SOURCE_DIR}/include
    PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/lame_config
        ${lame_SOURCE_DIR}/libmp3lame
)
target_compile_definitions(mp3lame PRIVATE HAVE_CONFIG_H)
# Kode C lama: jangan jadikan warning sebagai error, tapi tetap -O2.
target_compile_options(mp3lame PRIVATE -O2 -Wno-unused-but-set-variable)
target_link_libraries(mp3lame PUBLIC m)

# ---------------------------------------------------------------------------
# JNI wrapper yang dimuat Kotlin LameEncoder (System.loadLibrary("lame_jni")).
# ---------------------------------------------------------------------------
add_library(lame_jni SHARED lame_jni.cpp)
target_compile_features(lame_jni PRIVATE cxx_std_17)
target_link_libraries(lame_jni PRIVATE mp3lame log)
