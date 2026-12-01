package org.kalinka.kalinka

import android.content.Context
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.install.model.UpdateAvailability
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

fun registerPlayUpdateCheck(context: Context, messenger: BinaryMessenger) {
    MethodChannel(messenger, "org.kalinka.kalinka/play_updates").setMethodCallHandler { call, result ->
        if (call.method != "availableVersionCode") {
            result.notImplemented()
            return@setMethodCallHandler
        }
        AppUpdateManagerFactory.create(context).appUpdateInfo
            .addOnSuccessListener { info ->
                result.success(info.availableVersionCode().takeIf {
                    info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE
                })
            }
            .addOnFailureListener { result.error("play_unavailable", it.message, null) }
    }
}
