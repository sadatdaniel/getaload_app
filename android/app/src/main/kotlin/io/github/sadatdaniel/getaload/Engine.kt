package io.github.sadatdaniel.getaload

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/** The app's code. It outlives the screen while files are being saved (see Work), and then the next screen takes it over. */
object Engine {
    private const val NAME = "app"
    private var channel: MethodChannel? = null

    fun get(): FlutterEngine? = FlutterEngineCache.getInstance().get(NAME)

    fun keep(c: Context, e: FlutterEngine) {
        FlutterEngineCache.getInstance().put(NAME, e)
        channel = MethodChannel(e.dartExecutor.binaryMessenger, "getaload/system").also {
            it.setMethodCallHandler(Bridge(c.applicationContext))
        }
    }

    /** Runs the app without a screen. */
    fun start(c: Context) {
        val e = FlutterEngine(c.applicationContext)
        keep(c, e)
        e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
    }

    /** The screen goes and takes the engine with it. */
    fun forget() {
        FlutterEngineCache.getInstance().remove(NAME)
        channel = null
    }

    fun end() {
        val e = get() ?: return
        forget()
        e.destroy()
    }

    fun tell(what: String, how: Any) {
        channel?.invokeMethod(what, how)
    }
}
