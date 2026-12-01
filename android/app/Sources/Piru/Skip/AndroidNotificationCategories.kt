// Saves each notification category's actions where SkipUI's NotificationWorker reads them
// (vendor/skip-ui/0020): the shared preferences SkipUI keeps its requests in, one entry per
// category, actions separated by newlines and an action's identifier and title by a tab.
package piru.module

import android.content.Context
import skip.foundation.ProcessInfo

class AndroidNotificationCategories {
    companion object {
        private const val PREFERENCES = "__skip_usernotifications"
        private const val KEY_PREFIX = "category_actions_"

        /// Replaces every saved category with `encoded`: categories separated by U+001D, each a
        /// category identifier, a U+001C, then its actions in the form above.
        @JvmStatic
        fun save(encoded: String) {
            val context = ProcessInfo.processInfo.androidContext
            val preferences = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
            val editor = preferences.edit()
            for (key in preferences.all.keys) {
                if (key.startsWith(KEY_PREFIX)) editor.remove(key)
            }
            for (category in encoded.split('\u001D')) {
                val parts = category.split('\u001C', limit = 2)
                if (parts.size == 2 && parts[0].isNotEmpty() && parts[1].isNotEmpty()) {
                    editor.putString(KEY_PREFIX + parts[0], parts[1])
                }
            }
            editor.apply()
        }
    }
}
