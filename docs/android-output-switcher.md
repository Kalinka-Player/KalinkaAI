# Android output switcher

Android controls a renderer selected on the Kalinka server. A transfer changes the shared
destination and leaves the queue intact. The phone does not play the stream.

## Find the owner

| Change | Start here |
| --- | --- |
| Enable or disable native controls, change server | [Flutter notification provider](../lib/providers/media_notification_provider.dart) and [platform channel](../android/app/src/main/kotlin/org/kalinka/kalinka/KalinkaMediaPlugin.kt) |
| Notification, transport controls, sockets and reconnect | [KalinkaMediaService](../android/app/src/main/kotlin/org/kalinka/kalinka/KalinkaMediaService.kt) |
| Selection, transfer confirmation and volume requests | [KalinkaRouting](../android/app/src/main/kotlin/org/kalinka/kalinka/KalinkaRouting.kt) and [KalinkaRouteState](../android/app/src/main/kotlin/org/kalinka/kalinka/KalinkaRouteState.kt) |
| Android route descriptors and controller callbacks | [Provider service](../android/app/src/main/kotlin/org/kalinka/kalinka/KalinkaRouteProviderService.kt) and [manifest](../android/app/src/main/AndroidManifest.xml) |
| Hardware keys and visual feedback | [KalinkaVolumeKeys](../android/app/src/main/kotlin/org/kalinka/kalinka/KalinkaVolumeKeys.kt) and [Flutter overlay](../lib/widgets/foreground_volume_overlay.dart) |

## Session and route invariants

- The service owns one `MediaSessionCompat` (`KaiMediaSession`) and notification 1001.
  Let AndroidX MediaRouter configure the volume provider. Renderer IDs identify routes.
  The platform controller supplies the volume control ID.
- Keep both route service actions and the non-exported `MediaTransferReceiver` in the manifest.
  The provider shares the service process and publishes routes only while the service runs.
  Avoid registering it a second time through `addProvider`.
- Scope the selector to `<applicationId>.RENDERER` so debug and release installs cannot
  select each other's routes. Accept the empty client package AndroidX supplies for member
  controllers. Reject named foreign clients. Keep phone and Bluetooth transfer disabled.
- Attach routing before activating the session. Deactivate before detaching to avoid briefly
  advertising local playback. Reassociate on controller replacement, even for equal volume
  ranges. Release the selected route before removing descriptors.

| Android API | Behaviour to preserve |
| --- | --- |
| Below 30 | Static route controllers. Test debug and release installed together. |
| 30–33 | Dynamic session with one member. Offer transfers only. Omit unavailable destinations. |
| 34 and later | Keep one member, restrict visibility to the app, rank the current renderer first and explain unavailable rows. |

On API 30 and later, retain the passive [route observer](../android/app/src/main/kotlin/org/kalinka/kalinka/KalinkaRouteObserver.kt)
between connections. AndroidX needs the asynchronous release callback to retire the old controller.

## Follow a transfer

1. Seed inventory from `/renderer/list`. Apply `/queue/ws` replay and the
   `renderers_changed` and `current_renderer_changed` events. Poll every 15 seconds for
   older servers without topology events. Reject snapshots overtaken by a change.
2. A new user selection sends one `PUT /renderer/active` with `renderer_id`. Controller
   construction, replay, repeated selection and a second client's choice must stay silent.
3. Keep the last confirmed renderer until replay, an event or the refreshed list confirms the
   active ID. An accepted request alone cannot confirm a transfer. Clear pending state on
   failure or timeout and reconcile with the server.
4. Invalidate volume on a renderer change, discard queued writes for the previous output and
   reread `/device/get_volume`. Device socket events carry no renderer ID.

## Volume and disconnection

Expose variable volume only for a supported current output during playback, buffering or pause.
Treat unknown and inactive routes as fixed. Clamp and coalesce key and slider requests, serialize
`PUT /device/set_volume` writes and base relative changes on the latest requested level.
Ignore stale reads and intermediate device events during a burst. Read back after it ends.

With a focused, resumed Activity and an active remote output, consume both halves of a volume
keypress, including repeats. Fixed volume must leave the phone volume alone. Show the requested
level immediately. Server echoes and background events must leave the overlay closed.

The notification requires the service's connection, a current track, an attached output and
nonexclusive playback. A Flutter connection loss alone does not tear it down. Either native socket
closing clears routing and starts backoff. The service gives up after 30 seconds of outage.
Flutter enables it again on connection. Explicit disconnect, server change and teardown cancel
pending binds and requests.

**Stop casting** detaches this phone and hides its notification. Keep playback and the server's
renderer pin. The notification's **Stop** transport command stops the queue.

## Verify

From the repository root with the Android SDK installed, run the affected tests.

```sh
flutter build apk --debug
(cd android && ./gradlew :app:testDebugUnitTest :app:lintDebug)
flutter test test/media_notification_provider_test.dart test/connection_reconnect_test.dart
flutter test test/renderer_switcher_test.dart test/foreground_volume_overlay_test.dart
```

On a device, start with one renderer. Add a second with the same volume range and a fixed-volume
output. Transfer from the system picker, Flutter and a second client. Confirm one active session,
one selected renderer and uninterrupted playback. Check volume keys, lock screen, Wi-Fi loss,
reconnect, Stop casting and reconnecting to a different server. Record the API level and which
checks ran on hardware.

```sh
adb shell dumpsys media_session
adb shell dumpsys media_router
adb shell dumpsys activity service org.kalinka.kalinka.debug/org.kalinka.kalinka.KalinkaMediaService
```

For release builds, drop `.debug` from the application ID. Compare the session, selected route and
service flags before and after each transfer. Redact device and media details before sharing logs.
