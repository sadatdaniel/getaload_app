package io.github.sadatdaniel.getaload

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import androidx.annotation.RequiresApi
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Keeps the app running while it saves files to this phone, also when it was closed, and shows how far it is. The app
 * fetches the files itself (lib/state/phone.dart). Android 14 and newer have a mechanism for transfers a person started:
 * a job, which has no time limit and comes back when the network does. Older ones get a foreground service.
 */
object Work {
    private const val ID = 1
    private const val SAVING = "saving"
    private const val FINISHED = "finished"

    /** The job or service that runs now; it knows how to end itself. */
    var host: (() -> Unit)? = null

    /** There is something to save, whether or not Android has started the host yet. */
    var active = false
    private var title = ""
    private var text = ""
    private var percent = -1

    fun show(c: Context, title: String, text: String, percent: Int) {
        this.title = title
        this.text = text
        this.percent = percent
        if (host != null) return manager(c).notify(ID, notification(c))
        if (active) return // on its way
        active = true
        try {
            if (Build.VERSION.SDK_INT >= 34) schedule(c)
            else ContextCompat.startForegroundService(c, Intent(c, SaveService::class.java))
        } catch (_: Exception) {
            active = false // not allowed while the app is in the background: saving goes on as long as the app does
        }
    }

    fun done() {
        active = false
        host?.invoke()
        host = null
        // Nobody looks and nothing is left to do. Not at once: the app itself is asking for this right now.
        Handler(Looper.getMainLooper()).post { if (MainActivity.here == null && !active) Engine.end() }
    }

    @RequiresApi(34)
    private fun schedule(c: Context) {
        val job = JobInfo.Builder(ID, ComponentName(c, SaveJob::class.java))
            .setUserInitiated(true)
            .setRequiredNetwork(NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).build())
            .setEstimatedNetworkBytes(JobInfo.NETWORK_BYTES_UNKNOWN.toLong(), JobInfo.NETWORK_BYTES_UNKNOWN.toLong())
            .build()
        active = c.getSystemService(JobScheduler::class.java).schedule(job) == JobScheduler.RESULT_SUCCESS
    }

    const val NOTIFICATION = ID

    fun notification(c: Context): Notification = builder(c, SAVING, "downloads")
        .setContentTitle(title)
        .setContentText(text)
        .setProgress(100, percent.coerceAtLeast(0), percent < 0)
        .setOngoing(true)
        .setOnlyAlertOnce(true)
        .setCategory(NotificationCompat.CATEGORY_PROGRESS)
        .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        .addAction(
            0, "Pause",
            PendingIntent.getBroadcast(c, 0, Intent(c, PauseReceiver::class.java), PendingIntent.FLAG_IMMUTABLE)
        )
        .build()

    /** Something is ready; a tap on it hands [open] to the app. */
    fun tell(c: Context, id: Int, title: String, text: String, open: String) = manager(c).notify(
        open, id,
        builder(c, FINISHED, open).setContentTitle(title).setContentText(text).setAutoCancel(true).build()
    )

    private fun builder(c: Context, channel: String, open: String) = NotificationCompat.Builder(c, channel)
        .setSmallIcon(R.drawable.ic_notification)
        .setColor(0xFF4F46E5.toInt())
        .setContentIntent(
            PendingIntent.getActivity(
                c, open.hashCode(),
                Intent(c, MainActivity::class.java).setAction(MainActivity.OPEN).putExtra("open", open)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )
        )

    private fun manager(c: Context): NotificationManager {
        val m = c.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            m.createNotificationChannel(
                NotificationChannel(SAVING, "Saving to this phone", NotificationManager.IMPORTANCE_LOW)
            )
            m.createNotificationChannel(
                NotificationChannel(FINISHED, "Finished downloads", NotificationManager.IMPORTANCE_DEFAULT)
            )
        }
        return m
    }
}

/** Android 14 and newer. */
@RequiresApi(34)
class SaveJob : JobService() {
    override fun onStartJob(p: JobParameters): Boolean {
        // Android ended the app meanwhile and starts it for this: the app goes on with what it had noted down.
        val fresh = Engine.get() == null
        if (!fresh && !Work.active) return false // it was done before Android came round to it
        Work.active = true
        Work.host = { jobFinished(p, false) }
        setNotification(p, Work.NOTIFICATION, Work.notification(this), JOB_END_NOTIFICATION_POLICY_REMOVE)
        if (fresh) Engine.start(this) else Engine.tell("work", "go")
        return true
    }

    override fun onStopJob(p: JobParameters): Boolean {
        Work.host = null
        // Else the network is gone, for example: Android starts it again when that is back.
        val person = p.stopReason == JobParameters.STOP_REASON_USER || p.stopReason == JobParameters.STOP_REASON_CANCELLED_BY_APP
        Engine.tell("work", if (person) "pause" else "wait")
        return !person
    }
}

/** Android 7 to 13. */
class SaveService : Service() {
    private val awake by lazy {
        getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "getaload:saving")
    }

    override fun onBind(i: Intent?) = null

    override fun onStartCommand(i: Intent?, flags: Int, id: Int): Int {
        ServiceCompat.startForeground(
            this, Work.NOTIFICATION, Work.notification(this),
            if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0
        )
        Work.host = { stopSelf() }
        if (!Work.active) stopSelf() // it was done before Android came round to it
        else if (!awake.isHeld) awake.acquire(12 * 60 * 60 * 1000L)
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        if (awake.isHeld) awake.release()
        Work.host = null
        super.onDestroy()
    }
}

class PauseReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) = Engine.tell("work", "pause")
}
