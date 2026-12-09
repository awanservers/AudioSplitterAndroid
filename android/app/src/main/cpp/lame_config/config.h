/* config.h minimal untuk build LAME 3.100 di Android (bionic, arm64).
 *
 * Ditulis manual menggantikan hasil ./configure: hanya makro yang benar-benar
 * dicek source libmp3lame 3.100 dan yang memang tersedia di bionic.
 * Sengaja TIDAK mendefinisikan:
 *   HAVE_XMMINTRIN_H / HAVE_NASM  -> jalur SSE/x86, tidak ada di arm64
 *   HAVE_MPGLIB / DECODE_ON_THE_FLY -> decoder mpglib tidak dibundel;
 *     decode ditangani MediaCodec Android, LAME hanya encode.
 *   HAVE_ICONV, LIBSNDFILE, dll   -> tidak dipakai libmp3lame.
 */
#ifndef AUDIOSPLITTER_LAME_CONFIG_H
#define AUDIOSPLITTER_LAME_CONFIG_H

#define STDC_HEADERS 1

#define HAVE_ERRNO_H 1
#define HAVE_FCNTL_H 1
#define HAVE_INTTYPES_H 1
#define HAVE_LIMITS_H 1
#define HAVE_MEMORY_H 1
#define HAVE_STDINT_H 1
#define HAVE_STDLIB_H 1
#define HAVE_STRINGS_H 1
#define HAVE_STRING_H 1
#define HAVE_SYS_STAT_H 1
#define HAVE_SYS_TYPES_H 1
#define HAVE_UNISTD_H 1

#define HAVE_INT8_T 1
#define HAVE_INT16_T 1
#define HAVE_INT32_T 1
#define HAVE_INT64_T 1
#define HAVE_UINT8_T 1
#define HAVE_UINT16_T 1
#define HAVE_UINT32_T 1
#define HAVE_UINT64_T 1

/* float/double di arm64 adalah IEEE754 binary32/binary64.
 * config.h.in upstream: typedef ini hanya muncul bila HAVE_IEEE754_*_T
 * TIDAK terdefinisi, jadi makro itu sengaja tidak didefinisikan di sini. */
typedef float ieee754_float32_t;
typedef double ieee754_float64_t;
typedef long double ieee854_float80_t;

#define LAME_LIBRARY_BUILD 1

#endif /* AUDIOSPLITTER_LAME_CONFIG_H */
