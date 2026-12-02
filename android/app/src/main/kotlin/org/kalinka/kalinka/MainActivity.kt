package org.kalinka.kalinka

import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private val mediaPlugin = KalinkaMediaPlugin()
    private var resumed = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        registerPlayUpdateCheck(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        flutterEngine.plugins.add(mediaPlugin)
        flutterEngine.plugins.add(KalinkaDocumentsPlugin())
    }

    // Back past Home leaves the app running, as Android 12+ does for a launcher
    // activity. Finishing it would end the engine, and with it the media
    // notification, while the music plays on. Opened inside another app's
    // task, it finishes as before, back to that app.
    override fun popSystemNavigator(): Boolean = isTaskRoot && moveTaskToBack(false)

    override fun onResume() {
        super.onResume()
        resumed = true
    }

    override fun onPause() {
        resumed = false
        super.onPause()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean =
        mediaPlugin.dispatchVolumeKey(event, resumed && hasWindowFocus()) || super.dispatchKeyEvent(event)
}
