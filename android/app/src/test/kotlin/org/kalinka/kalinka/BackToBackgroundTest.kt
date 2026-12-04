package org.kalinka.kalinka

import android.app.Activity
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class BackToBackgroundTest {
    private class Dispatcher : OnBackInvokedDispatcher {
        val callbacks = mutableListOf<OnBackInvokedCallback>()

        override fun registerOnBackInvokedCallback(priority: Int, callback: OnBackInvokedCallback) {
            assertEquals(OnBackInvokedDispatcher.PRIORITY_DEFAULT, priority)
            callbacks.add(callback)
        }

        override fun unregisterOnBackInvokedCallback(callback: OnBackInvokedCallback) {
            callbacks.remove(callback)
        }

        fun back() = callbacks.single().onBackInvoked()
    }

    private lateinit var activity: Activity
    private lateinit var backToBackground: BackToBackground
    private val dispatcher = Dispatcher()

    @Before fun setup() {
        activity = Robolectric.buildActivity(Activity::class.java).setup().get()
        shadowOf(activity).setIsTaskRoot(true)
        backToBackground = BackToBackground(activity)
    }

    @Test fun backPastHomeSendsTheTaskToTheBackgroundInsteadOfFinishing() {
        backToBackground.follow(flutterHandlesBack = false, dispatcher)
        dispatcher.back()
        assertTrue(shadowOf(activity).isTaskMovedToBack)
        assertFalse(activity.isFinishing)
    }

    @Test fun itHoldsACallbackOnlyWhileFlutterHoldsNone() {
        backToBackground.follow(flutterHandlesBack = false, dispatcher)
        backToBackground.follow(flutterHandlesBack = false, dispatcher)
        assertEquals(1, dispatcher.callbacks.size)

        backToBackground.follow(flutterHandlesBack = true, dispatcher)
        assertTrue(dispatcher.callbacks.isEmpty())

        backToBackground.follow(flutterHandlesBack = false, dispatcher)
        assertEquals(1, dispatcher.callbacks.size)
    }

    @Test fun openedInsideAnotherAppsTaskTheBackStaysWithAndroid() {
        shadowOf(activity).setIsTaskRoot(false)
        backToBackground.follow(flutterHandlesBack = false, dispatcher)
        assertTrue(dispatcher.callbacks.isEmpty())
        assertFalse(backToBackground.moveToBackground())
    }

    @Test fun aBackTheTaskCannotTakeToTheBackgroundStillFinishes() {
        backToBackground.follow(flutterHandlesBack = false, dispatcher)
        shadowOf(activity).setIsTaskRoot(false)
        dispatcher.back()
        assertFalse(shadowOf(activity).isTaskMovedToBack)
        assertTrue(activity.isFinishing)
    }

    @Test fun flutterPoppingPastItsLastRouteSendsTheTaskToTheBackground() {
        assertTrue(backToBackground.moveToBackground())
        assertTrue(shadowOf(activity).isTaskMovedToBack)
    }
}
