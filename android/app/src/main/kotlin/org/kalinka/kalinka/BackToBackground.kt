package org.kalinka.kalinka

import android.app.Activity
import android.os.Build
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import androidx.annotation.RequiresApi

/**
 * @brief Sends the app to the background on a Back past Home, where Android would finish it.
 *
 * Finishing the activity ends the Flutter engine, and with it the media notification, while the
 * music plays on. Before Android 16 that Back goes through Flutter, which hands it to
 * [moveToBackground] from popSystemNavigator. From Android 16 predictive back is on: at its last
 * route Flutter withdraws its callback and the Back goes to Android, so [follow] takes it instead.
 *
 * @note Opened inside another app's task, the activity is not its task's root: it finishes as
 * before, back to that app.
 */
internal class BackToBackground(private val activity: Activity) {
    private var callback: OnBackInvokedCallback? = null

    /** @return whether the task went to the background; false leaves the Back to finish. */
    fun moveToBackground(): Boolean = activity.isTaskRoot && activity.moveTaskToBack(false)

    /**
     * Holds a Back callback exactly while Flutter holds none, so the two never compete.
     *
     * @param flutterHandlesBack what Flutter last passed to setFrameworkHandlesBack.
     */
    @RequiresApi(Build.VERSION_CODES.BAKLAVA)
    fun follow(
        flutterHandlesBack: Boolean,
        dispatcher: OnBackInvokedDispatcher = activity.onBackInvokedDispatcher,
    ) {
        val wanted = !flutterHandlesBack && activity.isTaskRoot
        val held = callback
        if (wanted && held == null) {
            val created = OnBackInvokedCallback { if (!moveToBackground()) activity.finish() }
            dispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, created)
            callback = created
        } else if (!wanted && held != null) {
            dispatcher.unregisterOnBackInvokedCallback(held)
            callback = null
        }
    }
}
