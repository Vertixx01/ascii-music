package media.vertixx.ascii_music

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/**
 * yt-dlp on the phone, for online mode. The Python it needs ships inside the app; nothing here
 * runs until online mode is set up. (The same engine as Lumora's.)
 */
object OnlineEngine {
    @Volatile private var ready = false
    private val lock = Any()

    /** Unpacks Python and yt-dlp on first use (a few seconds), then does nothing. */
    private fun ensure(context: Context) {
        synchronized(lock) {
            if (!ready) {
                YoutubeDL.getInstance().init(context)
                ready = true
            }
        }
    }

    fun attach(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        MethodChannel(messenger, "ascii_music/online").setMethodCallHandler { call, result ->
            when (call.method) {
                "kill" -> result.success(YoutubeDL.getInstance().destroyProcessById(call.argument<String>("id") ?: ""))
                "init", "update", "install", "run" -> thread(name = "ascii-music-online") {
                    try {
                        ensure(app)
                        val dl = YoutubeDL.getInstance()
                        val value: String? = when (call.method) {
                            "init" -> dl.versionName(app) ?: dl.version(app)
                            "update" -> {
                                // Downloads the newest yt-dlp release over the copy inside the app.
                                val status = dl.updateYoutubeDL(app, YoutubeDL.UpdateChannel.STABLE)
                                val now = dl.versionName(app) ?: dl.version(app)
                                android.util.Log.i("AsciiMusicOnline", "update: $status, now $now")
                                now
                            }
                            "install" -> {
                                // A yt-dlp release the app downloaded and checked: it replaces the
                                // engine's copy (written beside it, then moved over it in one step).
                                val from = File(call.argument<String>("path") ?: throw IllegalArgumentException("no path"))
                                val dir = File(app.noBackupFilesDir, "youtubedl-android/yt-dlp")
                                dir.mkdirs()
                                val next = File(dir, "yt-dlp.new")
                                from.copyTo(next, overwrite = true)
                                if (!next.renameTo(File(dir, "yt-dlp"))) throw IllegalStateException("could not replace yt-dlp")
                                "installed"
                            }
                            else -> {
                                val request = YoutubeDLRequest(emptyList())
                                request.addCommands(call.argument<List<String>>("args") ?: emptyList())
                                dl.execute(request, call.argument<String>("id"), null).out
                            }
                        }
                        main.post { result.success(value) }
                    } catch (e: Throwable) {
                        android.util.Log.e("AsciiMusicOnline", call.method, e)
                        main.post { result.error("ONLINE", e.message ?: e.toString(), null) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
