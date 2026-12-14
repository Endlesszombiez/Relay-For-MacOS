# Relay Companion for Galaxy

Relay can now receive new Google Messages **notification previews** from the optional Android app. Android remains the source of truth. No Google sign-in, browser session, change of default SMS app or hosted server is involved. The native app has no send capability in this mode.

## First trial

1. Build both apps or use the locally built copies. Transfer only `.build/android/Relay-Companion.apk` privately to your phone and install it if you trust the source. This is a locally signed development APK. If Android or Samsung blocks installation or restricts notification access, stop and note the exact warning. Keep your device protections enabled.
2. Use the same trusted, non-guest Wi-Fi on both devices. In Relay on the Mac, choose **Create pairing code**. Allow the app's local network access if prompted. Only this action starts the local receiver. Keep the code private. It expires after five minutes or one use.
3. In Relay Companion, tap **Scan Mac code**. Camera access is for scanning, and Android 17 also requests [local network access](https://developer.android.com/privacy-and-security/local-network-permission). Scan only your own Mac's code. Camera frames are processed on the phone.
4. Tap **Send a test to the Mac**. Look for **Test received** with a new count and time in the Mac sidebar, even with a conversation open. On the phone, the result appears under the button. A test creates no message or conversation and works without notification access. Sharing can be on or off. If the phone reports no confirmation, check the sidebar before retrying. An acknowledgement can be lost after the Mac receives a test. Check Wi-Fi and app-specific firewall permissions without disabling the firewall. Re-pair only if needed, since disconnecting clears Mac previews.
5. Only if comfortable, open **Notification access** on the phone and grant Relay Companion access. Android's [notification listener](https://developer.android.com/reference/android/service/notification/NotificationListenerService) permission covers more than Google Messages. The app filters for Google Messages in the current Android user, then processes only standard incoming text entries in messaging notifications. Previews can include sensitive text, names and verification codes. Keep your Mac private.
6. Return to the companion and choose **Start sharing previews**. Wait for a new Google Messages text notification. Look for it once on the Mac, then test **Pause sharing**. Report only success or failure, no screenshots or private content.

## Device trial

The owner confirmed that a real Google Messages notification reached the native Mac inbox on the Galaxy S24 FE. The initial test button did not show the expected success. The exact cause on that device is unknown. Mac 0.3.1 adds a persistent test count and timestamp, and requires a matching acknowledgement from Swift. Companion 0.2 runs tests independently of the notification queue and retains the result until the next test or disconnect. Retest on the Galaxy after updating both apps. Neither test checks the carrier route or outbound messaging.

## What arrives

The companion reads [MessagingStyle entries](https://developer.android.com/reference/android/app/Notification.MessagingStyle.Message) timestamped since sharing began. It never queries a message database or fetches earlier alerts. Muted, missing, redacted, nonstandard and media-only notifications may yield nothing. SMS, MMS and RCS cannot reliably be distinguished from this information. Mac conversations are labeled as previews. Group titles and sender names come from Android. Notification shortcuts or notification keys are hashed to group previews. Reposted alerts are deduplicated using a digest of their fields and occurrence number, not a Google Messages ID. Android can reuse keys or rewrite previews, so groups may split or combine and duplicate detection is approximate.

There is no replay guarantee, durable history, attachment transfer or outbound messaging. A disconnect, sleep, changed IP address, process termination, Android background restrictions or a full queue may lose previews. The Mac can keep showing paired after a phone disconnect because there is no heartbeat. Use the test button to check connectivity.

## Privacy and session lifetime

The Mac helper binds one ephemeral port on the first private IPv4 address on an en interface. The one-use QR contains the endpoint, a SHA-256 certificate fingerprint and a random 256-bit invitation. The Android client pins that exact certificate for TLS 1.3 and exchanges the invitation for a separate session secret. Each delivery authenticates inside TLS. The QR is generated locally. No QR, key or message text is intentionally written to disk. Protect the code from other cameras and screen sharing.

The receiver stops after eight hours, 5,000 retained previews, app exit or explicit disconnection. Mac previews remain in memory until cleared or quit. Messages are capped at 4,096 UTF-8 bytes per preview. The phone queue holds at most 40 waiting items. Pausing clears pending deliveries, but an in-flight delivery can finish. **Disconnect** on the phone forgets its key. **Disconnect and clear** on the Mac ends the receiver and clears that inbox. Neither action removes phone messages. Revoke Android notification access separately in Settings. To remove the companion, uninstall it. If the previous Chrome trial is still paired, remove only its test entry in Google Messages → Device pairing.

## Build and verify

Run `./scripts/relay test` and `./scripts/android test` from the repository root. The second command builds and verifies the APK, then exercises the companion's Java TLS code against a loopback-only Go receiver with synthetic inputs. Requirements include JDK 17+ with javac and keytool, Android platform android-37.0 and build tools 36.0.0. Override JAVA_HOME and ANDROID_HOME if needed. On the development Mac the script finds the existing DataGrip Java runtime and Android SDK. The first build downloads [ZXing core 3.5.4](https://github.com/zxing/zxing) from Maven Central and verifies its checksum. ZXing is Apache-2.0 licensed. Review redistribution notices before release.

Keep the development signing key in ignored build storage. Removing it can require uninstalling a previous debug build before reinstalling. This prototype has no production signing or distribution setup. Android camera handling uses the legacy Camera API and still needs verification on the Galaxy S24 FE.
