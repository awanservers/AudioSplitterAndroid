package com.awanservers.audiosplitter

/**
 * Encoder MP3 LAME (JNI). Satu instance = satu stream MP3.
 *
 * [channels] 1 (mono) atau 2 (stereo interleaved). PCM yang dikirim ke
 * [encode] adalah PCM16 interleaved sebanyak frames * channels sampel.
 * Tidak thread-safe: pakai dari satu thread saja, lalu [close].
 */
class LameEncoder(sampleRate: Int, channels: Int, bitrateKbps: Int) {

    private var handle: Long = nativeInit(sampleRate, channels, bitrateKbps)

    init {
        require(channels == 1 || channels == 2) { "channels harus 1 atau 2" }
        check(handle != 0L) {
            "LAME gagal inisialisasi (sampleRate=$sampleRate, " +
                "channels=$channels, bitrate=$bitrateKbps kbps)"
        }
    }

    /** Encode [frames] frame PCM16 interleaved; hasil boleh kosong (buffering LAME). */
    fun encode(pcm: ShortArray, frames: Int): ByteArray {
        check(handle != 0L) { "LameEncoder sudah ditutup" }
        if (frames <= 0) return ByteArray(0)
        return nativeEncode(handle, pcm, frames)
    }

    /** Keluarkan sisa frame terakhir. Panggil sekali sebelum [close]. */
    fun flush(): ByteArray {
        check(handle != 0L) { "LameEncoder sudah ditutup" }
        return nativeFlush(handle)
    }

    fun close() {
        if (handle != 0L) {
            nativeClose(handle)
            handle = 0L
        }
    }

    private external fun nativeInit(
        sampleRate: Int,
        channels: Int,
        bitrateKbps: Int,
    ): Long

    private external fun nativeEncode(
        handle: Long,
        pcm: ShortArray,
        frames: Int,
    ): ByteArray

    private external fun nativeFlush(handle: Long): ByteArray

    private external fun nativeClose(handle: Long)

    companion object {
        init {
            System.loadLibrary("lame_jni")
        }
    }
}
