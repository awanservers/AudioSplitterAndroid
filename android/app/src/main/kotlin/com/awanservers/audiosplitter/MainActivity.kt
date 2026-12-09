package com.awanservers.audiosplitter

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Jembatan Flutter <-> native.
 *
 * MethodChannel `com.awanservers.audiosplitter/audio`:
 *   pickAudioFile, getAudioInfo, analyzeRms, exportSegments, cancel
 * EventChannel `com.awanservers.audiosplitter/progress`: event progress
 *   {type, fraction, segmentIndex, totalSegments, currentFileName}
 *
 * Kerja berat jalan di satu background thread (serial, jadi analyze dan
 * export tidak pernah tumpang tindih); hasil dan progress selalu dikirim
 * balik lewat main thread.
 */
class MainActivity : FlutterActivity() {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()

    @Volatile
    private var progressSink: EventChannel.EventSink? = null

    private val engine: AudioEngine by lazy {
        AudioEngine(applicationContext) { event ->
            mainHandler.post { progressSink?.success(event) }
        }
    }

    private var pendingPickResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        EventChannel(messenger, PROGRESS_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(
                    arguments: Any?,
                    events: EventChannel.EventSink?,
                ) {
                    progressSink = events
                }

                override fun onCancel(arguments: Any?) {
                    progressSink = null
                }
            },
        )

        MethodChannel(messenger, AUDIO_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickAudioFile" -> pickAudioFile(result)
                "getAudioInfo" -> {
                    val uri = call.argument<String>("uri")
                    if (uri == null) {
                        result.error("bad_args", "Parameter uri kosong.", null)
                    } else {
                        runAsync(result, "info_failed") { engine.audioInfo(Uri.parse(uri)) }
                    }
                }
                "analyzeRms" -> {
                    val uri = call.argument<String>("uri")
                    val windowSec = call.argument<Number>("windowSec")
                        ?.toDouble() ?: 1.0
                    if (uri == null) {
                        result.error("bad_args", "Parameter uri kosong.", null)
                    } else {
                        runAsync(result, "analyze_failed") {
                            engine.analyzeRms(Uri.parse(uri), windowSec)
                        }
                    }
                }
                "exportSegments" -> {
                    val uri = call.argument<String>("uri")
                    if (uri == null) {
                        result.error("bad_args", "Parameter uri kosong.", null)
                    } else {
                        val segments = parseSegments(
                            call.argument<List<Map<String, Any?>>>("segments"))
                        val bitrateKbps = call.argument<Number>("bitrateKbps")
                            ?.toInt() ?: 192
                        val copyWhole = call.argument<Boolean>("copyWhole")
                            ?: false
                        val wholeFileName =
                            call.argument<String>("wholeFileName") ?: ""
                        runAsync(result, "export_failed") {
                            engine.exportSegments(
                                Uri.parse(uri), segments, bitrateKbps,
                                copyWhole, wholeFileName,
                            )
                        }
                    }
                }
                "cancel" -> result.success(engine.cancel())
                else -> result.notImplemented()
            }
        }
    }

    private fun parseSegments(
        raw: List<Map<String, Any?>>?,
    ): List<AudioEngine.Segment> {
        if (raw == null) return emptyList()
        return raw.mapIndexed { position, item ->
            AudioEngine.Segment(
                index = (item["index"] as? Number)?.toInt() ?: position,
                startSec = (item["startSec"] as? Number)?.toDouble() ?: 0.0,
                endSec = (item["endSec"] as? Number)?.toDouble() ?: 0.0,
                fileName = item["fileName"] as? String
                    ?: "lagu-${position + 1}.mp3",
            )
        }
    }

    /** Jalan di worker thread; balas result di main thread. */
    private fun runAsync(
        result: MethodChannel.Result,
        errorCode: String,
        block: () -> Any?,
    ) {
        worker.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (e: CancelledException) {
                mainHandler.post {
                    result.error("cancelled", "Operasi dibatalkan.", null)
                }
            } catch (e: ExportException) {
                mainHandler.post {
                    result.error(errorCode, e.message, null)
                }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error(
                        "native_error",
                        e.message ?: "Kesalahan native tidak dikenal.",
                        null,
                    )
                }
            }
        }
    }

    // ---------------------------------------------------------------- picker

    private fun pickAudioFile(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("already_active", "Pemilih file sudah terbuka.", null)
            return
        }
        pendingPickResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "audio/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf("audio/*", "application/ogg"),
            )
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQUEST_PICK_AUDIO)
        } catch (e: Exception) {
            pendingPickResult = null
            result.error(
                "picker_unavailable",
                "Pemilih file tidak tersedia di HP ini.",
                null,
            )
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: Intent?,
    ) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_PICK_AUDIO) return
        val result = pendingPickResult ?: return
        pendingPickResult = null

        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null) // user batal memilih
            return
        }
        try {
            contentResolver.takePersistableUriPermission(
                uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: SecurityException) {
            // Sebagian provider tidak memberi izin persisten; izin sesi
            // ini tetap cukup untuk analisis + export sekarang.
        }
        val (name, sizeBytes) = engine.queryNameSize(uri)
        result.success(
            mapOf(
                "uri" to uri.toString(),
                "name" to name,
                "sizeBytes" to sizeBytes,
                "mimeType" to (contentResolver.getType(uri) ?: ""),
            ),
        )
    }

    override fun onDestroy() {
        if (isFinishing) {
            engine.cancel()
            worker.shutdownNow()
        }
        super.onDestroy()
    }

    companion object {
        private const val AUDIO_CHANNEL =
            "com.awanservers.audiosplitter/audio"
        private const val PROGRESS_CHANNEL =
            "com.awanservers.audiosplitter/progress"
        private const val REQUEST_PICK_AUDIO = 1001
    }
}
