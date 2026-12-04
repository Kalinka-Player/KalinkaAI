package org.kalinka.kalinka

import android.os.Build
import android.os.Bundle
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private val mediaPlugin = KalinkaMediaPlugin()
    private var resumed = false
    private val backToBackground = BackToBackground(this)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) backToBackground.follow(backCallbackState)
    }

    override fun setFrameworkHandlesBack(frameworkHandlesBack: Boolean) {
        super.setFrameworkHandlesBack(frameworkHandlesBack)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) backToBackground.follow(frameworkHandlesBack)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        registerPlayUpdateCheck(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        flutterEngine.plugins.add(mediaPlugin)
        flutterEngine.plugins.add(KalinkaDocumentsPlugin())
    }

    override fun popSystemNavigator(): Boolean = backToBackground.moveToBackground()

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
