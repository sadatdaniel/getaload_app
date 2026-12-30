package io.github.sadatdaniel.getaload

import android.content.Intent
import android.os.Build
import android.webkit.CookieManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null

    // What another app handed over: {text} (a shared link, a magnet link) or {name, bytes} (a .torrent), or null.
    private fun shared(i: Intent?): Map<String, Any>? {
        val uri = i?.data
        return when {
            i == null || i.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0 -> null // reopened from Recents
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

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        shared(intent)?.let { channel?.invokeMethod("shared", it) }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "getaload/system")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            val cm = CookieManager.getInstance()
            when (call.method) {
                // The app was started by a share or a link: asked once, when the Dart side is ready.
                "shared" -> {
                    result.success(shared(intent))
                    intent = Intent()
                }
                // "Sign in to a site": the in-app page's cookies (HttpOnly ones too), then forget them.
                "cookies" -> result.success(cm.getCookie(call.argument<String>("url")) ?: "")
                "clearCookies" -> cm.removeAllCookies { cm.flush(); result.success(null) }
                // Self-update: which APK fits this phone, and hand a downloaded one to Android's installer.
                "abi" -> result.success(Build.SUPPORTED_ABIS.firstOrNull() ?: "")
                // For "Your devices": "Google Pixel 9".
                "model" -> {
                    val brand = Build.MANUFACTURER.replaceFirstChar { it.uppercase() }
                    result.success(if (Build.MODEL.startsWith(brand, true)) Build.MODEL else "$brand ${Build.MODEL}")
                }
                "installApk" -> {
                    val file = File(call.argument<String>("path")!!)
                    val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                    startActivity(
                        Intent(Intent.ACTION_VIEW)
                            .setDataAndType(uri, "application/vnd.android.package-archive")
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                    )
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private companion object {
        const val MAX_TORRENT = 24 shl 20
    }
}
