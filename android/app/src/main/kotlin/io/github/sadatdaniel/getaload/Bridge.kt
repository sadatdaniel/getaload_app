package io.github.sadatdaniel.getaload

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.webkit.CookieManager
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** What the app asks of Android. [app] is the application: this also runs while there is no screen. */
class Bridge(private val app: Context) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val cm by lazy { CookieManager.getInstance() }
        when (call.method) {
            // The app was started by a share, a link or a notification: asked once, when the Dart side is ready.
            "shared" -> result.success(MainActivity.here?.takeShared())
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
                view(File(call.argument<String>("path")!!), "application/vnd.android.package-archive")
                result.success(null)
            }
            // A saved file nothing in this app shows. False: no app on this phone does.
            "openFile" -> {
                val file = File(call.argument<String>("path")!!)
                val type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase())
                result.success(
                    try {
                        view(file, type ?: "*/*")
                        true
                    } catch (_: ActivityNotFoundException) { false }
                )
            }
            "work" -> {
                Work.show(app, call.argument("title")!!, call.argument("text")!!, call.argument("percent")!!)
                result.success(null)
            }
            "rest" -> {
                result.success(null) // first: this may end the engine
                Work.done()
            }
            "notify" -> {
                Work.tell(app, call.argument("id")!!, call.argument("title")!!, call.argument("text")!!, call.argument("open")!!)
                result.success(null)
            }
            "askToNotify" -> {
                val asked = app.getSharedPreferences("asked", Context.MODE_PRIVATE)
                val granted = Build.VERSION.SDK_INT < 33 ||
                    app.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
                val here = MainActivity.here
                if (!granted && here != null && !asked.getBoolean("notifications", false)) {
                    asked.edit().putBoolean("notifications", true).apply()
                    here.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun view(file: File, type: String) = app.startActivity(
        Intent(Intent.ACTION_VIEW)
            .setDataAndType(FileProvider.getUriForFile(app, "${app.packageName}.updates", file), type)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
    )
}
