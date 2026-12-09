package com.awanservers.audiosplitter

import android.content.ContentValues
import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.OpenableColumns
import java.io.IOException
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToLong
import kotlin.math.sqrt

/** Operasi dibatalkan user lewat method `cancel`. */
class CancelledException : Exception("Dibatalkan")

/** Kegagalan export; pesannya bahasa Indonesia, siap ditampilkan. */
class ExportException(message: String, cause: Throwable? = null) :
    Exception(message, cause)

/**
 * Mesin audio native: metadata, analisis RMS, export MP3 / salin utuh.
 *
 * Semua method blocking dan harus dipanggil dari background thread.
 * [onProgress] dipanggil dari thread yang sama; pemanggil yang meneruskan
 * ke EventChannel wajib mem-posting ke main thread.
 */
class AudioEngine(
    private val context: Context,
    private val onProgress: (Map<String, Any>) -> Unit,
) {
    private val cancelled = AtomicBoolean(false)
    private val running = AtomicBoolean(false)

    val isRunning: Boolean get() = running.get()

    /** Set flag batal. Mengembalikan true bila ada operasi yang berjalan. */
    fun cancel(): Boolean {
        cancelled.set(true)
        return running.get()
    }

    private fun checkCancelled() {
        if (cancelled.get()) throw CancelledException()
    }

    // ------------------------------------------------------------------ info

    fun audioInfo(uri: Uri): Map<String, Any?> {
        val (name, sizeBytes) = queryNameSize(uri)
        val mimeType = context.contentResolver.getType(uri) ?: ""

        var title = ""
        var artist = ""
        var album = ""
        var durationSec = 0.0
        var bitrateKbps = 0
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(context, uri)
            title = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_TITLE) ?: ""
            artist = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_ARTIST) ?: ""
            album = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_ALBUM) ?: ""
            durationSec = (retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: 0L) / 1000.0
            bitrateKbps = ((retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_BITRATE)
                ?.toIntOrNull() ?: 0) + 500) / 1000
        } catch (_: Exception) {
            // Metadata gagal dibaca bukan fatal; field track di bawah
            // masih bisa mengisi durasi/sample rate/channel.
        } finally {
            retriever.release()
        }

        var sampleRateHz = 0
        var channels = 0
        var trackMime = ""
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(context, uri, null)
            val track = selectAudioTrack(extractor)
            if (track >= 0) {
                val format = extractor.getTrackFormat(track)
                trackMime = format.getString(MediaFormat.KEY_MIME) ?: ""
                if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                    sampleRateHz = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                }
                if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                    channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                }
                if (durationSec <= 0.0 &&
                    format.containsKey(MediaFormat.KEY_DURATION)) {
                    durationSec =
                        format.getLong(MediaFormat.KEY_DURATION) / 1_000_000.0
                }
                if (bitrateKbps <= 0 &&
                    format.containsKey(MediaFormat.KEY_BIT_RATE)) {
                    bitrateKbps =
                        (format.getInteger(MediaFormat.KEY_BIT_RATE) + 500) / 1000
                }
            }
        } catch (_: Exception) {
            // Biarkan nol; Dart menampilkan "-" untuk yang tidak diketahui.
        } finally {
            extractor.release()
        }

        val effectiveMime = mimeType.ifEmpty { trackMime }
        if (bitrateKbps <= 0 && durationSec > 0 && sizeBytes > 0) {
            bitrateKbps = (sizeBytes * 8.0 / durationSec / 1000.0).toInt()
        }
        return mapOf(
            "uri" to uri.toString(),
            "name" to name,
            "title" to title,
            "artist" to artist,
            "album" to album,
            "durationSec" to durationSec,
            "format" to formatLabel(effectiveMime, name),
            "mimeType" to effectiveMime,
            "sampleRateHz" to sampleRateHz,
            "channels" to channels,
            "bitrateKbps" to bitrateKbps,
            "sizeBytes" to sizeBytes,
        )
    }

    // --------------------------------------------------------------- analyze

    /**
     * Decode streaming dan hitung RMS dB per jendela [windowSec] detik
     * (downmix mono, lantai -120 dB). PCM utuh tidak pernah dimuat.
     */
    fun analyzeRms(uri: Uri, windowSec: Double): Map<String, Any> {
        beginOperation()
        try {
            val durationSec = trackDurationSec(uri)
            val rmsDb = ArrayList<Double>()
            var windowFrames = 0L
            var framesInWindow = 0L
            var sumSquares = 0.0
            var lastProgressMs = 0L

            decode(uri, startSec = 0.0, endSec = null) { pcm, frames, channels, sampleRate, bufferStartSec ->
                if (windowFrames == 0L) {
                    windowFrames = max(1L, (sampleRate * windowSec).roundToLong())
                }
                var frame = 0
                while (frame < frames) {
                    val take = min(
                        frames - frame,
                        (windowFrames - framesInWindow).toInt(),
                    )
                    var i = frame * channels
                    val end = (frame + take) * channels
                    while (i < end) {
                        var mixed = 0
                        for (ch in 0 until channels) mixed += pcm[i + ch]
                        val mono = mixed.toDouble() / channels / 32768.0
                        sumSquares += mono * mono
                        i += channels
                    }
                    framesInWindow += take
                    frame += take
                    if (framesInWindow >= windowFrames) {
                        rmsDb.add(rmsToDb(sumSquares, framesInWindow))
                        sumSquares = 0.0
                        framesInWindow = 0
                    }
                }
                val now = System.currentTimeMillis()
                if (now - lastProgressMs >= PROGRESS_THROTTLE_MS) {
                    lastProgressMs = now
                    val fraction = if (durationSec > 0) {
                        (bufferStartSec / durationSec).coerceIn(0.0, 1.0)
                    } else 0.0
                    onProgress(progressEvent("analyze", fraction, 0, 0, ""))
                }
            }
            if (framesInWindow > 0) {
                rmsDb.add(rmsToDb(sumSquares, framesInWindow))
            }
            onProgress(progressEvent("analyze", 1.0, 0, 0, ""))
            return mapOf(
                "rmsDb" to rmsDb,
                "windowSec" to windowSec,
                "durationSec" to durationSec,
            )
        } finally {
            endOperation()
        }
    }

    private fun rmsToDb(sumSquares: Double, frames: Long): Double {
        if (frames <= 0 || sumSquares <= 0.0) return RMS_FLOOR_DB
        val db = 20.0 * log10(sqrt(sumSquares / frames))
        return max(RMS_FLOOR_DB, db)
    }

    // ---------------------------------------------------------------- export

    data class Segment(
        val index: Int,
        val startSec: Double,
        val endSec: Double,
        val fileName: String,
    ) {
        val durationSec: Double get() = max(0.0, endSec - startSec)
    }

    /**
     * Export semua segmen ke Music/AudioSplitter.
     * [copyWhole] true: salin stream asli apa adanya dengan [wholeFileName].
     * Mengembalikan nama file yang benar-benar tersimpan (MediaStore bisa
     * menambah " (1)" bila nama bentrok).
     */
    fun exportSegments(
        uri: Uri,
        segments: List<Segment>,
        bitrateKbps: Int,
        copyWhole: Boolean,
        wholeFileName: String,
    ): Map<String, Any> {
        beginOperation()
        try {
            val saved = if (copyWhole) {
                listOf(copyWhole(uri, wholeFileName))
            } else {
                exportMp3Segments(uri, segments, bitrateKbps)
            }
            return mapOf("saved" to saved)
        } finally {
            endOperation()
        }
    }

    private fun copyWhole(uri: Uri, fileName: String): String {
        val mime = mimeFromExtension(fileName)
            ?: context.contentResolver.getType(uri)
            ?: "audio/*"
        onProgress(progressEvent("export", 0.0, 1, 1, fileName))
        val savedName = writeToMediaStore(fileName, mime) { out ->
            val input = context.contentResolver.openInputStream(uri)
                ?: throw ExportException("File sumber tidak bisa dibuka.")
            input.use { stream ->
                val buffer = ByteArray(64 * 1024)
                val total = queryNameSize(uri).second
                var copied = 0L
                var lastProgressMs = 0L
                while (true) {
                    checkCancelled()
                    val read = stream.read(buffer)
                    if (read < 0) break
                    out.write(buffer, 0, read)
                    copied += read
                    val now = System.currentTimeMillis()
                    if (total > 0 && now - lastProgressMs >= PROGRESS_THROTTLE_MS) {
                        lastProgressMs = now
                        onProgress(progressEvent(
                            "export",
                            (copied.toDouble() / total).coerceIn(0.0, 1.0),
                            1, 1, fileName,
                        ))
                    }
                }
            }
        }
        onProgress(progressEvent("export", 1.0, 1, 1, fileName))
        return savedName
    }

    private fun exportMp3Segments(
        uri: Uri,
        segments: List<Segment>,
        bitrateKbps: Int,
    ): List<String> {
        if (segments.isEmpty()) {
            throw ExportException("Tidak ada segmen untuk di-export.")
        }
        val totalDuration = segments.sumOf { it.durationSec }
        val saved = ArrayList<String>(segments.size)
        var completedDuration = 0.0

        segments.forEachIndexed { position, segment ->
            checkCancelled()
            val segmentNumber = position + 1
            var lastProgressMs = 0L
            fun report(elapsedInSegment: Double) {
                val done = completedDuration +
                    min(elapsedInSegment, segment.durationSec)
                val fraction = if (totalDuration > 0) {
                    (done / totalDuration).coerceIn(0.0, 1.0)
                } else 0.0
                onProgress(progressEvent(
                    "export", fraction, segmentNumber, segments.size,
                    segment.fileName,
                ))
            }
            report(0.0)

            val savedName = writeToMediaStore(segment.fileName, "audio/mpeg") { out ->
                var encoder: LameEncoder? = null
                try {
                    decode(uri, segment.startSec, segment.endSec) {
                            pcm, frames, channels, sampleRate, bufferStartSec ->
                        if (encoder == null) {
                            encoder = LameEncoder(
                                sampleRate, min(channels, 2), bitrateKbps)
                        }
                        val enc = encoder!!
                        val (interleaved, outFrames) =
                            toEncoderPcm(pcm, frames, channels)
                        val mp3 = enc.encode(interleaved, outFrames)
                        if (mp3.isNotEmpty()) out.write(mp3)
                        val now = System.currentTimeMillis()
                        if (now - lastProgressMs >= PROGRESS_THROTTLE_MS) {
                            lastProgressMs = now
                            report(bufferStartSec - segment.startSec)
                        }
                    }
                    val enc = encoder
                        ?: throw ExportException(
                            "Tidak ada audio yang bisa di-decode pada " +
                                "\"${segment.fileName}\".")
                    val tail = enc.flush()
                    if (tail.isNotEmpty()) out.write(tail)
                } finally {
                    encoder?.close()
                }
            }
            saved.add(savedName)
            completedDuration += segment.durationSec
            report(segment.durationSec)
        }
        return saved
    }

    /**
     * PCM decoder -> PCM encoder: mono tetap mono, stereo tetap stereo,
     * >2 channel di-downmix ke stereo (FL/FR + center 0.5 bila ada).
     */
    private fun toEncoderPcm(
        pcm: ShortArray,
        frames: Int,
        channels: Int,
    ): Pair<ShortArray, Int> {
        if (channels <= 2) return pcm to frames
        val out = ShortArray(frames * 2)
        for (frame in 0 until frames) {
            val base = frame * channels
            val center = if (channels > 2) pcm[base + 2] / 2 else 0
            out[frame * 2] =
                (pcm[base] + center).coerceIn(-32768, 32767).toShort()
            out[frame * 2 + 1] =
                (pcm[base + 1] + center).coerceIn(-32768, 32767).toShort()
        }
        return out to frames
    }

    /**
     * Tulis satu file ke MediaStore Music/AudioSplitter dengan IS_PENDING.
     * Bila [write] gagal / dibatalkan, entri parsial dihapus.
     * Mengembalikan DISPLAY_NAME aktual.
     */
    private fun writeToMediaStore(
        fileName: String,
        mimeType: String,
        write: (OutputStream) -> Unit,
    ): String {
        val resolver = context.contentResolver
        val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        } else {
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        }
        val values = ContentValues().apply {
            put(MediaStore.Audio.Media.DISPLAY_NAME, fileName)
            put(MediaStore.Audio.Media.MIME_TYPE, mimeType)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Audio.Media.RELATIVE_PATH, "Music/AudioSplitter")
                put(MediaStore.Audio.Media.IS_PENDING, 1)
            }
        }
        val itemUri = resolver.insert(collection, values)
            ?: throw ExportException(
                "Tidak bisa membuat file \"$fileName\" di Music/AudioSplitter.")
        try {
            val out = resolver.openOutputStream(itemUri)
                ?: throw ExportException("Tidak bisa membuka \"$fileName\" untuk ditulis.")
            out.use { write(it) }
            checkCancelled()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val done = ContentValues().apply {
                    put(MediaStore.Audio.Media.IS_PENDING, 0)
                }
                resolver.update(itemUri, done, null, null)
            }
            return queryDisplayName(itemUri) ?: fileName
        } catch (e: CancelledException) {
            resolver.delete(itemUri, null, null)
            throw e
        } catch (e: ExportException) {
            resolver.delete(itemUri, null, null)
            throw e
        } catch (e: Exception) {
            resolver.delete(itemUri, null, null)
            throw ExportException(
                "Export \"$fileName\" gagal: ${e.message ?: e.javaClass.simpleName}",
                e,
            )
        }
    }

    // ---------------------------------------------------------------- decode

    /**
     * Decode streaming rentang [startSec]..[endSec] (null = sampai habis).
     * Callback menerima PCM16 interleaved yang sudah dipotong tepat di batas
     * rentang berdasarkan PTS buffer, jadi segmen tidak meleset satu buffer.
     */
    private fun decode(
        uri: Uri,
        startSec: Double,
        endSec: Double?,
        onPcm: (
            pcm: ShortArray,
            frames: Int,
            channels: Int,
            sampleRate: Int,
            bufferStartSec: Double,
        ) -> Unit,
    ) {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            try {
                extractor.setDataSource(context, uri, null)
            } catch (e: IOException) {
                throw ExportException("File sumber tidak bisa dibuka.", e)
            }
            val track = selectAudioTrack(extractor)
            if (track < 0) {
                throw ExportException("File ini tidak punya track audio.")
            }
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            val mime = format.getString(MediaFormat.KEY_MIME)
                ?: throw ExportException("Format audio tidak dikenali.")
            if (startSec > 0) {
                extractor.seekTo(
                    (startSec * 1_000_000).toLong(),
                    MediaExtractor.SEEK_TO_PREVIOUS_SYNC,
                )
            }
            codec = try {
                MediaCodec.createDecoderByType(mime).apply {
                    configure(format, null, null, 0)
                    start()
                }
            } catch (e: Exception) {
                throw ExportException(
                    "Decoder untuk format ini tidak tersedia di HP ini.", e)
            }

            var channels = if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            } else 2
            var sampleRate = if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            } else 44100
            var pcmEncoding = AudioFormat.ENCODING_PCM_16BIT

            val endUs = endSec?.let { (it * 1_000_000).toLong() }
            var inputDone = false
            var outputDone = false
            val bufferInfo = MediaCodec.BufferInfo()

            while (!outputDone) {
                checkCancelled()

                if (!inputDone) {
                    val inputIndex = codec.dequeueInputBuffer(DEQUEUE_TIMEOUT_US)
                    if (inputIndex >= 0) {
                        val inputBuffer = codec.getInputBuffer(inputIndex)
                        val sampleTimeUs = extractor.sampleTime
                        val size = if (inputBuffer != null) {
                            extractor.readSampleData(inputBuffer, 0)
                        } else -1
                        if (size < 0 || (endUs != null && sampleTimeUs > endUs)) {
                            codec.queueInputBuffer(
                                inputIndex, 0, 0, 0,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                            )
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(
                                inputIndex, 0, size, sampleTimeUs, 0)
                            extractor.advance()
                        }
                    }
                }

                val outputIndex = codec.dequeueOutputBuffer(
                    bufferInfo, DEQUEUE_TIMEOUT_US)
                when {
                    outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFormat = codec.outputFormat
                        if (outFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                            channels = outFormat.getInteger(
                                MediaFormat.KEY_CHANNEL_COUNT)
                        }
                        if (outFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            sampleRate = outFormat.getInteger(
                                MediaFormat.KEY_SAMPLE_RATE)
                        }
                        if (outFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                            pcmEncoding = outFormat.getInteger(
                                MediaFormat.KEY_PCM_ENCODING)
                        }
                    }
                    outputIndex >= 0 -> {
                        val isEos = bufferInfo.flags and
                            MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                        if (bufferInfo.size > 0) {
                            val outputBuffer = codec.getOutputBuffer(outputIndex)
                            if (outputBuffer != null) {
                                emitTrimmed(
                                    outputBuffer, bufferInfo, channels,
                                    sampleRate, pcmEncoding, startSec, endSec,
                                    onPcm,
                                )
                            }
                        }
                        codec.releaseOutputBuffer(outputIndex, false)
                        if (isEos) outputDone = true
                        // Sudah melewati akhir segmen: tidak perlu menunggu EOS.
                        if (endUs != null &&
                            bufferInfo.presentationTimeUs > endUs) {
                            outputDone = true
                        }
                    }
                    // INFO_TRY_AGAIN_LATER / INFO_OUTPUT_BUFFERS_CHANGED: lanjut.
                }
            }
        } finally {
            try {
                codec?.stop()
            } catch (_: Exception) {
            }
            codec?.release()
            extractor.release()
        }
    }

    /** Potong satu buffer PCM decoder ke rentang segmen lalu teruskan. */
    private fun emitTrimmed(
        buffer: ByteBuffer,
        info: MediaCodec.BufferInfo,
        channels: Int,
        sampleRate: Int,
        pcmEncoding: Int,
        startSec: Double,
        endSec: Double?,
        onPcm: (ShortArray, Int, Int, Int, Double) -> Unit,
    ) {
        val bytesPerSample = if (pcmEncoding == AudioFormat.ENCODING_PCM_FLOAT) 4 else 2
        val frameBytes = bytesPerSample * channels
        if (frameBytes <= 0) return
        val totalFrames = info.size / frameBytes
        if (totalFrames <= 0) return

        val bufferStartSec = info.presentationTimeUs / 1_000_000.0
        var skipFrames = 0
        if (bufferStartSec < startSec) {
            skipFrames = ((startSec - bufferStartSec) * sampleRate)
                .roundToLong().toInt().coerceIn(0, totalFrames)
        }
        var frames = totalFrames - skipFrames
        if (endSec != null) {
            val availableSec = endSec - (bufferStartSec + skipFrames.toDouble() / sampleRate)
            if (availableSec <= 0) return
            frames = min(frames, (availableSec * sampleRate).roundToLong().toInt())
        }
        if (frames <= 0) return

        buffer.position(info.offset + skipFrames * frameBytes)
        buffer.limit(info.offset + (skipFrames + frames) * frameBytes)
        val slice = buffer.slice().order(ByteOrder.nativeOrder())
        val pcm = ShortArray(frames * channels)
        if (pcmEncoding == AudioFormat.ENCODING_PCM_FLOAT) {
            val floats = slice.asFloatBuffer()
            for (i in pcm.indices) {
                pcm[i] = (floats.get(i) * 32767f)
                    .toInt().coerceIn(-32768, 32767).toShort()
            }
        } else {
            slice.asShortBuffer().get(pcm)
        }
        onPcm(
            pcm, frames, channels, sampleRate,
            bufferStartSec + skipFrames.toDouble() / sampleRate,
        )
    }

    // ---------------------------------------------------------------- helper

    private fun beginOperation() {
        cancelled.set(false)
        running.set(true)
    }

    private fun endOperation() {
        running.set(false)
    }

    private fun progressEvent(
        type: String,
        fraction: Double,
        segmentIndex: Int,
        totalSegments: Int,
        currentFileName: String,
    ): Map<String, Any> = mapOf(
        "type" to type,
        "fraction" to fraction.coerceIn(0.0, 1.0),
        "segmentIndex" to segmentIndex,
        "totalSegments" to totalSegments,
        "currentFileName" to currentFileName,
    )

    private fun selectAudioTrack(extractor: MediaExtractor): Int {
        for (i in 0 until extractor.trackCount) {
            val mime = extractor.getTrackFormat(i)
                .getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith("audio/")) return i
        }
        return -1
    }

    private fun trackDurationSec(uri: Uri): Double {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(context, uri, null)
            val track = selectAudioTrack(extractor)
            if (track >= 0) {
                val format = extractor.getTrackFormat(track)
                if (format.containsKey(MediaFormat.KEY_DURATION)) {
                    return format.getLong(MediaFormat.KEY_DURATION) / 1_000_000.0
                }
            }
        } catch (_: Exception) {
        } finally {
            extractor.release()
        }
        return 0.0
    }

    fun queryNameSize(uri: Uri): Pair<String, Long> {
        var name = ""
        var size = 0L
        try {
            context.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null, null, null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (nameIndex >= 0 && !cursor.isNull(nameIndex)) {
                        name = cursor.getString(nameIndex) ?: ""
                    }
                    val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) {
                        size = cursor.getLong(sizeIndex)
                    }
                }
            }
        } catch (_: Exception) {
        }
        if (name.isEmpty()) name = uri.lastPathSegment ?: "audio"
        return name to size
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            context.contentResolver.query(
                uri, arrayOf(MediaStore.Audio.Media.DISPLAY_NAME),
                null, null, null,
            )?.use { cursor ->
                if (cursor.moveToFirst() && !cursor.isNull(0)) {
                    cursor.getString(0)
                } else null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun formatLabel(mimeType: String, fileName: String): String {
        val fromMime = when (mimeType.lowercase()) {
            "audio/mpeg" -> "MP3"
            "audio/mp4", "audio/m4a", "audio/x-m4a" -> "M4A"
            "audio/aac", "audio/aac-adts" -> "AAC"
            "audio/ogg", "application/ogg" -> "OGG"
            "audio/opus" -> "OPUS"
            "audio/flac", "audio/x-flac" -> "FLAC"
            "audio/wav", "audio/x-wav", "audio/wave" -> "WAV"
            "audio/amr" -> "AMR"
            "audio/3gpp" -> "3GP"
            "audio/midi", "audio/x-midi" -> "MIDI"
            else -> ""
        }
        if (fromMime.isNotEmpty()) return fromMime
        val ext = fileName.substringAfterLast('.', "")
        return if (ext.isNotEmpty() && ext.length <= 5) ext.uppercase() else "Audio"
    }

    private fun mimeFromExtension(fileName: String): String? {
        return when (fileName.substringAfterLast('.', "").lowercase()) {
            "mp3" -> "audio/mpeg"
            "m4a" -> "audio/mp4"
            "aac" -> "audio/aac"
            "ogg", "oga" -> "audio/ogg"
            "opus" -> "audio/opus"
            "flac" -> "audio/flac"
            "wav" -> "audio/wav"
            "amr" -> "audio/amr"
            "3gp" -> "audio/3gpp"
            else -> null
        }
    }

    companion object {
        private const val RMS_FLOOR_DB = -120.0
        private const val PROGRESS_THROTTLE_MS = 200L
        private const val DEQUEUE_TIMEOUT_US = 10_000L
    }
}
