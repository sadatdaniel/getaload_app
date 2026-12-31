package io.github.sadatdaniel.getaload

import android.content.Context
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    // What another app handed over: {text} (a shared link, a magnet link) or {name, bytes} (a .torrent); {open} when one
    // of our notifications was tapped; or null.
    private fun shared(i: Intent?): Map<String, Any>? {
        val uri = i?.data
        return when {
            i == null || i.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0 -> null // reopened from Recents
            i.action == OPEN -> i.getStringExtra("open")?.let { mapOf("open" to it) }
            i.action == Intent.ACTION_SEND -> i.getStringExtra(Intent.EXTRA_TEXT)?.let { mapOf("text" to it) }
            i.action != Intent.ACTION_VIEW || uri == null -> null
            uri.scheme == "magnet" -> mapOf("text" to uri.toString())
            uri.scheme == "content" -> try {
                contentResolver.openInputStream(uri)?.use { s ->
                    val b = readAtMost(s, MAX_TORRENT + 1)
                    if (b.size > MAX_TORRENT) null else mapOf("name" to "shared.torrent", "bytes" to b)
                }
            } catch (_: Exception) { null } // the other app withdrew the file
            else -> null
        }
    }

    // InputStream.readNBytes needs Android 13.
    private fun readAtMost(s: java.io.InputStream, max: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val buf = ByteArray(64 * 1024)
        while (out.size() < max) {
            val n = s.read(buf, 0, minOf(buf.size, max - out.size()))
            if (n < 0) break
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    fun takeShared(): Map<String, Any>? = shared(intent).also { intent = Intent() }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        shared(intent)?.let { Engine.tell("shared", it) }
    }

    // While files are being saved the engine outlives this screen, and the next one takes it over (see Work). There is
    // only ever one screen (singleTask): two would each run the app, and both would write the same files.
    private var left: FlutterEngine? = null
    override fun provideFlutterEngine(context: Context) = left
    override fun shouldDestroyEngineWithHost() = !Work.active

    override fun onCreate(savedInstanceState: Bundle?) {
        if (here == null) left = Engine.get() // never one that another screen still uses
        here = this
        super.onCreate(savedInstanceState)
        if (left != null) takeShared()?.let { Engine.tell("shared", it) } // the app is past the point where it asks
    }

    override fun onDestroy() {
        if (here === this) here = null
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        Engine.keep(this, flutterEngine)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        super.cleanUpFlutterEngine(flutterEngine)
        if (shouldDestroyEngineWithHost()) Engine.forget()
    }

    companion object {
        const val OPEN = "io.github.sadatdaniel.getaload.OPEN"
        private const val MAX_TORRENT = 24 shl 20

        /** The screen, while there is one. */
        var here: MainActivity? = null
            private set
    }
}
