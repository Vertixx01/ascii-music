package media.vertixx.ascii_music

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

// AudioServiceActivity keeps one Flutter engine for the app and its background playback.
class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        OnlineEngine.attach(flutterEngine.dartExecutor.binaryMessenger, this)
        val main = Handler(Looper.getMainLooper())
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ascii_music/app").setMethodCallHandler { call, result ->
            when (call.method) {
                // Back on the main screen sends the app behind the others, as music players do, so
                // whatever is playing keeps playing.
                "background" -> {
                    moveTaskToBack(true)
                    result.success(true)
                }
                // Turns a file the audio engine cannot read (AAC, Opus) into a WAV it can, with the
                // phone's own decoders. Runs off the main thread: a long track takes a second or two.
                "decode" -> {
                    val input = call.argument<String>("input")
                    val output = call.argument<String>("output")
                    if (input == null || output == null) {
                        result.error("ARGS", "input and output are needed", null)
                    } else {
                        Thread {
                            try {
                                decodeToWav(input, output)
                                main.post { result.success(output) }
                            } catch (error: Throwable) {
                                File(output).delete()
                                main.post { result.error("DECODE", error.message ?: error.toString(), null) }
                            }
                        }.start()
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun decodeToWav(input: String, output: String) {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        val out = RandomAccessFile(output, "rw")
        try {
            extractor.setDataSource(input)
            var track = -1
            for (n in 0 until extractor.trackCount) {
                val mime = extractor.getTrackFormat(n).getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("audio/")) {
                    track = n
                    break
                }
            }
            if (track < 0) throw IllegalStateException("no audio in this file")
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(format, null, null, 0)
            codec.start()

            var rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            out.setLength(0)
            out.write(ByteArray(44)) // the header, written once the size is known
            var written = 0L
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var chunk = ByteArray(0)
            while (!outputDone) {
                if (!inputDone) {
                    val index = codec.dequeueInputBuffer(10_000)
                    if (index >= 0) {
                        val buffer = codec.getInputBuffer(index)!!
                        val size = extractor.readSampleData(buffer, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val index = codec.dequeueOutputBuffer(info, 10_000)
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val changed = codec.outputFormat
                    rate = changed.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    channels = changed.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                } else if (index >= 0) {
                    if (info.size > 0) {
                        val buffer = codec.getOutputBuffer(index)!!
                        if (chunk.size < info.size) chunk = ByteArray(info.size)
                        buffer.position(info.offset)
                        buffer.get(chunk, 0, info.size)
                        out.write(chunk, 0, info.size)
                        written += info.size
                    }
                    codec.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                }
            }
            if (written == 0L) throw IllegalStateException("the decoder gave no sound")
            out.seek(0)
            out.write(wavHeader(written, rate, channels))
        } finally {
            out.close()
            try { codec?.stop() } catch (_: Throwable) {}
            codec?.release()
            extractor.release()
        }
    }

    private fun wavHeader(dataSize: Long, rate: Int, channels: Int): ByteArray {
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray())
        header.putInt((36 + dataSize).toInt())
        header.put("WAVE".toByteArray())
        header.put("fmt ".toByteArray())
        header.putInt(16)
        header.putShort(1) // PCM
        header.putShort(channels.toShort())
        header.putInt(rate)
        header.putInt(rate * channels * 2)
        header.putShort((channels * 2).toShort())
        header.putShort(16)
        header.put("data".toByteArray())
        header.putInt(dataSize.toInt())
        return header.array()
    }
}
