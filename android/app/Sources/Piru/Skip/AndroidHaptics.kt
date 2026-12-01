// The haptics PlatformHaptics plays (PlatformCompat+Android.swift), where iOS uses UIKit's
// feedback generators: the activity's window performs the matching HapticFeedbackConstants,
// which follow the system's touch-feedback setting the way iOS's follow System Haptics.
package piru.module

import android.os.Build
import android.view.HapticFeedbackConstants
import androidx.activity.ComponentActivity
import java.lang.ref.WeakReference

class AndroidHaptics {
    companion object {
        private var activity: WeakReference<ComponentActivity>? = null

        @JvmStatic
        fun register(activity: ComponentActivity) {
            this.activity = WeakReference(activity)
        }

        /// 0 success, 1 impact, 2 error: the order of PlatformHaptics' members.
        @JvmStatic
        fun play(kind: Int) {
            val activity = activity?.get() ?: return
            val constant = when (kind) {
                0 -> if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.VIRTUAL_KEY
                2 -> if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.REJECT else HapticFeedbackConstants.LONG_PRESS
                else -> HapticFeedbackConstants.VIRTUAL_KEY
            }
            activity.runOnUiThread {
                activity.window?.decorView?.performHapticFeedback(constant)
            }
        }
    }
}
