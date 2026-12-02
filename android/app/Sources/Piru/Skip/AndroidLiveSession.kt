// The Live Activity's Android counterpart (Android/Platform/LiveActivity+Android.swift): one
// ongoing notification for the session in progress. It names what is active, says which phase
// comes next, and counts down to it on its own, so it stays right between the app's updates.
// It removes itself when the last curve runs out, even when Piru is not running. On the lock
// screen it shows only "Piru" unless the person lets notifications show their content there.
package piru.module

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import skip.foundation.ProcessInfo

class AndroidLiveSession {
    companion object {
        private const val CHANNEL = "piru.live-session"
        private const val ID = 0x5049_5255 // "PIRU"

        private val context: Context get() = ProcessInfo.processInfo.androidContext

        /// Whether the session notification is on screen now.
        @JvmStatic
        fun isShowing(): Boolean {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            return manager.activeNotifications.any { it.id == ID }
        }

        /// Posts or replaces the notification. `nextMillis` is when the next phase begins (0 for
        /// none); `endMillis` is when the last curve runs out, where the notification removes
        /// itself. Returns false when notifications are off for Piru, as iOS's start fails when
        /// Live Activities are.
        @JvmStatic
        fun show(
            channelName: String,
            title: String,
            text: String,
            nextMillis: Long,
            endMillis: Long,
            color: Int,
            link: String,
        ): Boolean {
            val context = context
            val manager = NotificationManagerCompat.from(context)
            if (!manager.areNotificationsEnabled()) return false
            if (Build.VERSION.SDK_INT >= 26) {
                val channel = NotificationChannel(CHANNEL, channelName, NotificationManager.IMPORTANCE_LOW)
                channel.setShowBadge(false)
                (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).createNotificationChannel(channel)
            }
            val open = Intent(Intent.ACTION_VIEW, Uri.parse(link)).setPackage(context.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val pending = PendingIntent.getActivity(context, ID, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            var icon = context.resources.getIdentifier("ic_notification", "drawable", context.packageName)
            if (icon == 0) icon = android.R.drawable.stat_notify_chat
            val public = NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(icon)
                .setContentTitle("Piru")
                .setColor(color)
                .build()
            val builder = NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(icon)
                .setContentTitle(title)
                .setContentText(text)
                .setColor(color)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setPublicVersion(public)
                .setContentIntent(pending)
            if (nextMillis > 0) {
                builder.setWhen(nextMillis)
                    .setShowWhen(true)
                    .setUsesChronometer(true)
                    .setChronometerCountDown(true)
            } else {
                builder.setShowWhen(false)
            }
            val remaining = endMillis - System.currentTimeMillis()
            if (remaining > 0) builder.setTimeoutAfter(remaining)
            return try {
                manager.notify(ID, builder.build())
                true
            } catch (error: SecurityException) {
                false
            }
        }

        @JvmStatic
        fun hide() {
            NotificationManagerCompat.from(context).cancel(ID)
        }
    }
}
