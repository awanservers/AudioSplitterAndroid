// JNI wrapper LAME untuk Kotlin com.awanservers.audiosplitter.LameEncoder.
// Handle = pointer lame_t (lame_global_flags*) yang disimpan sebagai jlong.
// Semua fungsi dipanggil dari satu background thread export; tidak thread-safe
// untuk handle yang sama, dan memang tidak dipakai bersamaan.
#include <jni.h>

#include <cstdio>
#include <cstdint>
#include <vector>

#include "lame.h"

namespace {

lame_t fromHandle(jlong handle) {
    return reinterpret_cast<lame_t>(static_cast<intptr_t>(handle));
}

jbyteArray toByteArray(JNIEnv* env, const unsigned char* data, int size) {
    jbyteArray result = env->NewByteArray(size);
    if (result == nullptr) return nullptr;  // OutOfMemoryError sudah terlempar
    if (size > 0) {
        env->SetByteArrayRegion(result, 0, size,
                                reinterpret_cast<const jbyte*>(data));
    }
    return result;
}

jbyteArray throwEncodeError(JNIEnv* env, int code) {
    jclass cls = env->FindClass("java/lang/RuntimeException");
    if (cls != nullptr) {
        char msg[96];
        snprintf(msg, sizeof(msg), "LAME encode gagal (kode %d)", code);
        env->ThrowNew(cls, msg);
    }
    return nullptr;
}

// Ukuran buffer MP3 menurut dokumentasi lame.h: 1.25 * num_samples + 7200.
int mp3BufferSize(int frames) { return frames * 5 / 4 + 7200; }

}  // namespace

extern "C" {

JNIEXPORT jlong JNICALL
Java_com_awanservers_audiosplitter_LameEncoder_nativeInit(
        JNIEnv* /*env*/, jobject /*thiz*/,
        jint sampleRate, jint channels, jint bitrateKbps) {
    lame_t gfp = lame_init();
    if (gfp == nullptr) return 0;
    lame_set_in_samplerate(gfp, sampleRate);
    // MP3 maksimal 48 kHz; sumber di atas itu di-resample LAME ke 48 kHz.
    if (sampleRate > 48000) lame_set_out_samplerate(gfp, 48000);
    lame_set_num_channels(gfp, channels);
    lame_set_brate(gfp, bitrateKbps);
    lame_set_mode(gfp, channels == 1 ? MONO : JOINT_STEREO);
    lame_set_quality(gfp, 2);
    lame_set_VBR(gfp, vbr_off);
    if (lame_init_params(gfp) < 0) {
        lame_close(gfp);
        return 0;
    }
    return static_cast<jlong>(reinterpret_cast<intptr_t>(gfp));
}

JNIEXPORT jbyteArray JNICALL
Java_com_awanservers_audiosplitter_LameEncoder_nativeEncode(
        JNIEnv* env, jobject /*thiz*/, jlong handle,
        jshortArray pcm, jint frames) {
    lame_t gfp = fromHandle(handle);
    if (gfp == nullptr || pcm == nullptr || frames <= 0) {
        return toByteArray(env, nullptr, 0);
    }
    const int channels = lame_get_num_channels(gfp);
    jshort* samples = env->GetShortArrayElements(pcm, nullptr);
    if (samples == nullptr) return nullptr;

    std::vector<unsigned char> out(static_cast<size_t>(mp3BufferSize(frames)));
    int written;
    if (channels == 1) {
        // Mono: buffer_l == buffer_r, LAME hanya membaca buffer_l.
        written = lame_encode_buffer(gfp, samples, samples, frames,
                                     out.data(),
                                     static_cast<int>(out.size()));
    } else {
        written = lame_encode_buffer_interleaved(
                gfp, samples, frames, out.data(),
                static_cast<int>(out.size()));
    }
    env->ReleaseShortArrayElements(pcm, samples, JNI_ABORT);

    if (written < 0) return throwEncodeError(env, written);
    return toByteArray(env, out.data(), written);
}

JNIEXPORT jbyteArray JNICALL
Java_com_awanservers_audiosplitter_LameEncoder_nativeFlush(
        JNIEnv* env, jobject /*thiz*/, jlong handle) {
    lame_t gfp = fromHandle(handle);
    if (gfp == nullptr) return toByteArray(env, nullptr, 0);
    std::vector<unsigned char> out(7200);
    const int written = lame_encode_flush(gfp, out.data(),
                                          static_cast<int>(out.size()));
    if (written < 0) return throwEncodeError(env, written);
    return toByteArray(env, out.data(), written);
}

JNIEXPORT void JNICALL
Java_com_awanservers_audiosplitter_LameEncoder_nativeClose(
        JNIEnv* /*env*/, jobject /*thiz*/, jlong handle) {
    lame_t gfp = fromHandle(handle);
    if (gfp != nullptr) lame_close(gfp);
}

}  // extern "C"
