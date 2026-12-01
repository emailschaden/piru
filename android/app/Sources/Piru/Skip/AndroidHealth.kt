// The Android side of Health (Android/Platform/Health+Android.swift): Health Connect, where iOS
// reads Apple Health. Piru reads the same five things, and only reads: heart rate, resting heart
// rate, blood pressure and workouts for a session's window, and the latest body weight. Each read
// is a blocking call the Swift side makes off the main thread; the permission sheet's answer goes
// back through the bridged AndroidHealthResults.
//
// Health Connect, unlike HealthKit, says which permissions are granted, but not whether a missing
// one was refused: after two refusals it stops showing the sheet and answers no at once. So Piru
// remembers which permissions it has asked for, and offers Connect only while one has never been
// asked, as iOS offers it only while a type is undetermined. Health Connect's own settings are
// where access changes after that (`openSettings`).
package piru.module

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.method.LinkMovementMethod
import android.text.util.Linkify
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResultLauncher
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.HealthConnectFeatures
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.BloodPressureRecord
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.HeartRateRecord
import androidx.health.connect.client.records.Record
import androidx.health.connect.client.records.RestingHeartRateRecord
import androidx.health.connect.client.records.WeightRecord
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import java.lang.ref.WeakReference
import java.time.Duration
import java.time.Instant
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject

class AndroidHealth {
    companion object {
        /// The Health Connect app on Android 13 and earlier; Android 14 and later build it in.
        private const val PROVIDER = "com.google.android.apps.healthdata"
        private const val PREFERENCES = "piru.health"
        private const val ASKED = "asked"

        /// `status()`'s answers, matching HealthConnectStatus's order in Swift.
        private const val AVAILABLE = 0
        private const val NEEDS_INSTALL = 1
        private const val UNAVAILABLE = 2

        /// How far before a session a heart-rate series or a workout may start and still reach
        /// into it. A record that began earlier is still read; its samples are cut to the window.
        private val LOOKBACK: Duration = Duration.ofDays(1)

        private val HEART_RATE = HealthPermission.getReadPermission(HeartRateRecord::class)
        private val RESTING_HEART_RATE = HealthPermission.getReadPermission(RestingHeartRateRecord::class)
        private val BLOOD_PRESSURE = HealthPermission.getReadPermission(BloodPressureRecord::class)
        private val EXERCISE = HealthPermission.getReadPermission(ExerciseSessionRecord::class)
        private val WEIGHT = HealthPermission.getReadPermission(WeightRecord::class)

        /// Every type Piru reads. Health Connect lets an app read only the last 30 days before
        /// its first grant unless it also holds the history permission, which a past session's
        /// heart rate needs, so that is asked for wherever Health Connect offers it.
        private val TYPES = setOf(HEART_RATE, RESTING_HEART_RATE, BLOOD_PRESSURE, EXERCISE, WEIGHT)

        private var context: Context? = null
        private var activity: WeakReference<Activity>? = null
        private var permissionLauncher: ActivityResultLauncher<Set<String>>? = null
        private var requested: Set<String> = emptySet()

        /// Registers the permission sheet, which Android allows only while the activity is
        /// created.
        @JvmStatic
        fun register(activity: ComponentActivity) {
            context = activity.applicationContext
            this.activity = WeakReference(activity)
            permissionLauncher = activity.registerForActivityResult(
                PermissionController.createRequestPermissionResultContract(PROVIDER),
            ) { _ ->
                remember(activity.applicationContext, requested)
                AndroidHealthResults.shared.didRequestAccess()
            }
        }

        /// Whether Health Connect can be used on this phone: built in or installed, needing an
        /// install or update from Google Play, or not offered on this phone at all.
        @JvmStatic
        fun status(): Int {
            val context = context ?: return UNAVAILABLE
            return when (HealthConnectClient.getSdkStatus(context, PROVIDER)) {
                HealthConnectClient.SDK_AVAILABLE -> AVAILABLE
                HealthConnectClient.SDK_UNAVAILABLE_PROVIDER_UPDATE_REQUIRED -> NEEDS_INSTALL
                else -> UNAVAILABLE
            }
        }

        /// Whether a permission Piru reads has never been asked for. Blocks on Health Connect,
        /// so Swift calls it off the main thread.
        @JvmStatic
        fun wouldPrompt(): Boolean {
            val context = context ?: return false
            val client = client(context) ?: return false
            return try {
                val wanted = runBlocking { wanted(client) }
                val granted = runBlocking { client.permissionController.getGrantedPermissions() }
                val asked = asked(context)
                wanted.any { it !in granted && it !in asked }
            } catch (error: Exception) {
                android.util.Log.e("Piru", "Health Connect permission check failed", error)
                false
            }
        }

        /// Shows Health Connect's permission sheet for every type Piru reads. The answer reaches
        /// AndroidHealthResults.didRequestAccess. Blocks on Health Connect for the feature check,
        /// so Swift calls it off the main thread; the launch itself is posted to the main one.
        @JvmStatic
        fun requestAccess(): Boolean {
            val context = context ?: return false
            val launcher = permissionLauncher ?: return false
            val client = client(context) ?: return false
            val wanted = try {
                runBlocking { wanted(client) }
            } catch (error: Exception) {
                TYPES
            }
            val host = activity?.get() ?: return false
            host.runOnUiThread {
                requested = wanted
                try {
                    launcher.launch(wanted)
                } catch (error: Exception) {
                    android.util.Log.e("Piru", "Health Connect permission sheet failed", error)
                    AndroidHealthResults.shared.didRequestAccess()
                }
            }
            return true
        }

        /// Opens Health Connect on Piru's permissions, where access is changed after the first
        /// answer.
        @JvmStatic
        fun openSettings(): Boolean {
            val host = activity?.get() ?: return false
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                Intent("android.health.connect.action.MANAGE_HEALTH_PERMISSIONS")
                    .putExtra(Intent.EXTRA_PACKAGE_NAME, host.packageName)
            } else {
                Intent(HealthConnectClient.ACTION_HEALTH_CONNECT_SETTINGS)
            }
            return start(host, intent)
        }

        /// Opens Google Play on Health Connect, for a phone that needs it installed or updated.
        @JvmStatic
        fun openInstall(): Boolean {
            val host = activity?.get() ?: return false
            val uri = Uri.parse("market://details?id=$PROVIDER&url=healthconnect%3A%2F%2Fonboarding")
            val intent = Intent(Intent.ACTION_VIEW, uri)
                .setPackage("com.android.vending")
                .putExtra("overlay", true)
                .putExtra("callerId", host.packageName)
            return start(host, intent)
        }

        /// Heart rate, blood pressure and workouts in [startMillis, endMillis), and the latest
        /// resting heart rate, as JSON for HealthConnectVitals in Swift. A type Piru may not read,
        /// or whose read fails, comes back empty, the way an unreadable HealthKit type does.
        /// Null when Health Connect cannot be reached at all. Blocks; Swift calls it off the main
        /// thread.
        @JvmStatic
        fun readVitals(startMillis: Long, endMillis: Long): String? {
            val context = context ?: return null
            val client = client(context) ?: return null
            val start = Instant.ofEpochMilli(startMillis)
            val end = Instant.ofEpochMilli(endMillis)
            return try {
                runBlocking {
                    val granted = client.permissionController.getGrantedPermissions()
                    val out = JSONObject()
                    out.put("heartRate", if (HEART_RATE in granted) heartRate(client, start, end) else JSONArray())
                    out.put("bloodPressure", if (BLOOD_PRESSURE in granted) bloodPressure(client, start, end) else JSONArray())
                    out.put("workouts", if (EXERCISE in granted) workouts(client, start, end) else JSONArray())
                    if (RESTING_HEART_RATE in granted) {
                        latestRestingHeartRate(client)?.let { out.put("restingHeartRate", it) }
                    }
                    out.toString()
                }
            } catch (error: Exception) {
                android.util.Log.e("Piru", "Health Connect vitals read failed", error)
                null
            }
        }

        /// The latest body weight in kilograms, or -1 when none is readable (no access, no data,
        /// or a failed read). Blocks; Swift calls it off the main thread.
        @JvmStatic
        fun latestWeightKg(): Double {
            val context = context ?: return -1.0
            val client = client(context) ?: return -1.0
            return try {
                runBlocking {
                    if (WEIGHT !in client.permissionController.getGrantedPermissions()) return@runBlocking -1.0
                    latest<WeightRecord>(client)?.weight?.inKilograms ?: -1.0
                }
            } catch (error: Exception) {
                android.util.Log.e("Piru", "Health Connect weight read failed", error)
                -1.0
            }
        }

        // Reads

        private suspend fun heartRate(client: HealthConnectClient, start: Instant, end: Instant): JSONArray {
            val out = JSONArray()
            softly("heart rate") {
                val samples = readAll<HeartRateRecord>(client, TimeRangeFilter.between(start.minus(LOOKBACK), end))
                    .flatMap { it.samples }
                    .filter { !it.time.isBefore(start) && it.time.isBefore(end) }
                    .sortedBy { it.time }
                for (sample in samples) {
                    out.put(JSONArray().put(sample.time.toEpochMilli()).put(sample.beatsPerMinute.toDouble()))
                }
            }
            return out
        }

        private suspend fun bloodPressure(client: HealthConnectClient, start: Instant, end: Instant): JSONArray {
            val out = JSONArray()
            softly("blood pressure") {
                for (record in readAll<BloodPressureRecord>(client, TimeRangeFilter.between(start, end)).sortedBy { it.time }) {
                    out.put(
                        JSONArray()
                            .put(record.time.toEpochMilli())
                            .put(record.systolic.inMillimetersOfMercury)
                            .put(record.diastolic.inMillimetersOfMercury),
                    )
                }
            }
            return out
        }

        /// Every workout overlapping the window: a run that started before the session still
        /// covers the heart rate inside it.
        private suspend fun workouts(client: HealthConnectClient, start: Instant, end: Instant): JSONArray {
            val out = JSONArray()
            softly("workouts") {
                val sessions = readAll<ExerciseSessionRecord>(client, TimeRangeFilter.between(start.minus(LOOKBACK), end))
                    .filter { it.endTime.isAfter(it.startTime) && it.endTime.isAfter(start) && it.startTime.isBefore(end) }
                for (session in sessions) {
                    out.put(JSONArray().put(session.startTime.toEpochMilli()).put(session.endTime.toEpochMilli()))
                }
            }
            return out
        }

        private suspend fun latestRestingHeartRate(client: HealthConnectClient): Double? {
            var bpm: Double? = null
            softly("resting heart rate") {
                bpm = latest<RestingHeartRateRecord>(client)?.beatsPerMinute?.toDouble()
            }
            return bpm
        }

        private suspend inline fun <reified T : Record> latest(client: HealthConnectClient): T? =
            client.readRecords(
                ReadRecordsRequest(
                    recordType = T::class,
                    timeRangeFilter = TimeRangeFilter.before(Instant.now()),
                    ascendingOrder = false,
                    pageSize = 1,
                ),
            ).records.firstOrNull()

        private suspend inline fun <reified T : Record> readAll(client: HealthConnectClient, filter: TimeRangeFilter): List<T> {
            val out = mutableListOf<T>()
            var token: String? = null
            do {
                val response = client.readRecords(ReadRecordsRequest(recordType = T::class, timeRangeFilter = filter, pageToken = token))
                out += response.records
                token = response.pageToken
            } while (token != null)
            return out
        }

        /// One type's read: a failure leaves that type empty and the others intact.
        private suspend fun softly(what: String, read: suspend () -> Unit) {
            try {
                read()
            } catch (error: Exception) {
                android.util.Log.e("Piru", "Health Connect $what read failed", error)
            }
        }

        // Permissions

        private suspend fun wanted(client: HealthConnectClient): Set<String> {
            val history = client.features.getFeatureStatus(HealthConnectFeatures.FEATURE_READ_HEALTH_DATA_HISTORY) ==
                HealthConnectFeatures.FEATURE_STATUS_AVAILABLE
            return if (history) TYPES + HealthPermission.PERMISSION_READ_HEALTH_DATA_HISTORY else TYPES
        }

        private fun asked(context: Context): Set<String> =
            context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).getStringSet(ASKED, null) ?: emptySet()

        private fun remember(context: Context, permissions: Set<String>) {
            val preferences = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
            preferences.edit().putStringSet(ASKED, asked(context) + permissions).apply()
        }

        private fun client(context: Context): HealthConnectClient? =
            if (HealthConnectClient.getSdkStatus(context, PROVIDER) == HealthConnectClient.SDK_AVAILABLE) {
                HealthConnectClient.getOrCreate(context, PROVIDER)
            } else {
                null
            }

        private fun start(host: Activity, intent: Intent): Boolean =
            try {
                host.startActivity(intent)
                true
            } catch (error: ActivityNotFoundException) {
                false
            }
    }
}

/// What Piru reads from Health Connect and why, which Health Connect shows from its permission
/// sheet ("Read privacy policy") and from its app settings. It refuses to show an app's sheet
/// at all without this screen. Plain Android views, so it opens without starting the app's UI.
class HealthPermissionsRationaleActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val padding = (24 * resources.displayMetrics.density).toInt()
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(padding, padding, padding, padding)
        }
        column.addView(
            TextView(this).apply {
                text = string("health_rationale_title")
                textSize = 22f
                setPadding(0, 0, 0, padding / 2)
            },
        )
        column.addView(
            TextView(this).apply {
                text = string("health_rationale_body")
                textSize = 16f
                Linkify.addLinks(this, Linkify.WEB_URLS)
                movementMethod = LinkMovementMethod.getInstance()
            },
        )
        setContentView(
            ScrollView(this).apply {
                fitsSystemWindows = true
                addView(column, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            },
        )
    }

    /// Looked up by name: the strings live in the app module's resources.
    private fun string(name: String): String {
        val id = resources.getIdentifier(name, "string", packageName)
        return if (id != 0) getString(id) else ""
    }
}
