# Relay Companion for Galaxy

Relay for Mac 0.7.0 and Relay Companion 0.6 work together on Wi-Fi or through your [Docker server over 5G](server.md). Google Messages stays on your Galaxy. You can start a conversation without first receiving an alert. Sharing alerts and allowing Mac messaging are independent choices. **Update the Mac first.** The new companion waits for the Mac to check each sender before sharing content. An older Mac cannot answer that check.

## Update an existing connection

1. Expand **Paired via server** or **Paired locally** and save an encrypted copy if you want to keep the current inbox. Quit the older build with ⌘Q. Quitting clears in-memory previews. Open the new Relay app on your Mac, then install the new companion over the previous APK and open it. No Docker or Cloudflare changes are required.
2. If both apps remembered the pairing in Mac 0.6.0 and Companion 0.5, try **Send a test to the Mac** first. If you used a temporary connection or the credentials are unavailable, pair again. For Cloudflare choose **Server · 5G**, keep the same endpoint and key, leave **Remember this Galaxy** checked and scan a fresh code. Disconnect an obsolete pairing on the phone first.
3. Allow Mac notifications when prompted. On the Galaxy, enable **Start sharing previews** and **Allow Mac messaging**. Direct SMS can stay off. The bell menu on the Mac includes **Test Notification…**. Choose **Reply** in that test banner and enter any sample text. The sidebar confirms a successful reply for five seconds and the text is discarded locally. macOS uses Relay’s bundle icon for notifications and may cache an older icon.
4. Close the Mac window with ⌘W. Relay stays in the menu bar. When a new Google Messages notification arrives, expand the banner to reply or click it to reopen the thread. Check the result on the Galaxy before repeating any uncertain send. Quit with ⌘Q to stop receiving messages. Reopen Relay to reconnect.

## Manage conversations

The connection section starts open when unpaired and closes on pairing. While paired, expand it to review the connection, phone test count, save or disconnect. It closes again after 45 seconds.

Right-click a conversation or choose **…** in its header. These controls affect Relay on this Mac. Google Messages, other group members and existing encrypted copies stay unchanged.

- **Mute Conversation** clears current Mac alerts and unread counts. Messages still appear and remain searchable. Choose **Unmute Conversation** for future alerts.
- **Delete Conversation** removes the live thread, draft, photo and alerts after confirmation. Relay remembers the cutoff so older previews with the same conversation identifier stay deleted. A newer message may start the thread again.
- **Block** removes that sender’s current previews and filters future ones across conversations. In a group, use **Block Sender** to pick a participant. Other people’s previews remain. Group replies still reach the whole group. Affected reply actions are cleared until a new eligible alert arrives.
- **Bell → Blocked Contacts…** lets you unblock or enter a display name or phone number in advance. Unblocking permits future previews. It does not fetch missed messages. Outgoing-only number threads support deletion. Mute and per-sender blocking appear on incoming threads.

The Mac stores blocked names and identifiers, muted thread hashes and deletion cutoffs in a separate local Keychain item. These rules survive quitting and forgetting a phone. If Relay cannot load them, previews pause until you unlock Keychain and choose **Retry Keychain**. If a save fails, Relay keeps the last saved rules and reports the error.

With Companion 0.6 the Galaxy first sends a timestamp and SHA-256 digests of the thread, display name and any available contact identity inside the authenticated TLS connection. Names and numbers can be guessable from hashes. If denied or the check fails, the companion withholds the title, sender name, preview text, photo and reply action. The Mac checks again before adding anything to the inbox. Older companions transmit content before Mac-side filtering.

Relay prefers the Android sender identifier when both sides have one. Otherwise it uses the normalized display name or exposed phone number. Names can collide, a number may be unavailable, and changed names, identifiers or country codes can break matching. Mentions, quoted text and group titles from others can still include a blocked name. This feature does not block the person on the Galaxy.

## Notifications and replies

- New previews outside the conversation currently in view increment the sidebar, menu bar and Dock counts. One banner per conversation is kept. Opening the conversation or marking it read clears its Mac alerts. This does not mark the phone conversation read.
- The bell menu controls notifications, sound and privacy. Hiding previews also hides names in the menu bar and removes the inline Reply action so you never reply to an unidentified conversation. Notification Center can retain previews. Check macOS lock screen and Focus settings.
- With a remembered pairing, Relay displays the name and small contact picture when a one-to-one Google Messages alert includes a supported bitmap. Initials are used otherwise. Relay does not import the phone address book.
- In an incoming conversation, type a reply and press Return or click the send arrow. A reply goes to the whole conversation, including groups. The Galaxy must still have a matching Google Messages reply action and Mac messaging must be connected. Dismissing or replacing the phone alert can expire it. Typed drafts stay in memory per thread. Relay does not resend a request after an unknown result.
- **Reply** confirms that Android accepted the action. Google Messages chooses RCS or SMS/MMS. Relay cannot verify delivery or guarantee RCS. To start a new conversation, continue to use **⌘N**.

## First trial

1. Build both apps or use the locally built copies. Transfer only `.build/android/Relay-Companion.apk` privately to your phone and install it if you trust the source. This is a locally signed development APK. If Android or Samsung blocks installation or restricts notification access, stop and note the exact warning. Keep your device protections enabled.
2. Use the same trusted, non-guest Wi-Fi on both devices. In Relay on the Mac, choose **Create pairing code**. Allow the app's local network access if prompted. Only this action starts the local receiver. Keep the code private. It expires after five minutes or one use.
3. In Relay Companion, tap **Scan Mac code**. Camera access is for scanning, and Android 17 Wi-Fi pairing also requests [local network access](https://developer.android.com/privacy-and-security/local-network-permission). Scan only your own Mac's code. Camera frames are processed on the phone.
4. Tap **Send a test to the Mac**. Expand the pairing section and look for **Test received** with a new count and time in the Mac sidebar, even with a conversation open. On the phone, the result appears under the button. A test creates no message or conversation and works without notification access. Sharing can be on or off. If the phone reports no confirmation, check the sidebar before retrying. An acknowledgement can be lost after the Mac receives a test. Check Wi-Fi and app-specific firewall permissions without disabling the firewall. Re-pair only if needed, since disconnecting clears Mac previews.
5. Only if comfortable, open **Notification access** on the phone and grant Relay Companion access. Android's [notification listener](https://developer.android.com/reference/android/service/notification/NotificationListenerService) permission covers more than Google Messages. The app filters for Google Messages in the current Android user, then processes only standard incoming text entries in messaging notifications. Previews can include sensitive text, names and verification codes. Keep your Mac private.
6. Return to the companion and choose **Start sharing previews**. Wait for a new Google Messages text notification. Look for it once on the Mac, then test **Pause sharing**. Report only success or failure, no screenshots or private content.

## Compose from your Mac

1. On the phone, tap **Allow Mac messaging**. Allow Relay to show its ongoing notification and draft alerts. This starts a [remote messaging foreground service](https://developer.android.com/develop/background-work/services/fgs/service-types#remote-messaging). You can leave preview sharing off. To end outgoing access, tap **Stop Mac messaging**. To forget the pairing, disconnect on both devices.
2. When the sidebar says messaging is on, press **⌘N**. Enter a single number (7–15 digits, optional leading +) or choose a number from **Contacts** on your Mac. Relay uses only your selection. Verify the recipient before confirming. Short codes, extensions and multiple recipients are unsupported.
3. **Google Messages draft** is the default. After **Review** and **Transfer draft**, open Relay Companion within five minutes. Choose **Review draft in Google Messages** or discard the draft. Only one pending draft is held at a time. The [Android handoff](https://developer.android.com/guide/components/intents-common#Messaging) targets Google Messages explicitly. Check recipient, body and the displayed RCS/SMS route on the Galaxy before tapping Send. Relay has no automatic RCS initiation or automatic fallback to direct SMS. The Mac keeps the entry labeled as a draft because it cannot see the phone's final action.
4. **Direct SMS** is optional. Stop Mac messaging, check **Also allow direct SMS**, start messaging again and grant Android permission if available. Android [restricts SEND_SMS](https://developer.android.com/reference/android/Manifest.permission#SEND_SMS). If denied, keep your device protections enabled and use drafts. Confirming **Send SMS** on the Mac authorizes immediate [SMS submission](https://developer.android.com/reference/android/telephony/SmsManager) from the default SMS SIM with no extra phone confirmation. Check the default SIM first. Up to ten SMS segments per request are allowed. Carrier charges may apply.
5. **Inline reply** requires sharing an incoming Google Messages alert with a supported [text reply action](https://developer.android.com/reference/android/app/RemoteInput). The phone checks that the alert and action are still active. Updates, dismissal, pausing sharing or use can invalidate a reply even if the button is still visible. The reply can go to an entire group. Google Messages chooses the transport. Relay never infers a number from the alert title.
6. SMS and reply results indicate submission to Android only. Requests expire after 20 seconds. There is no automatic retry. Check Google Messages before repeating a request with an unknown outcome. Number-based outgoing conversations and incoming previews are kept separate because an alert need not identify a phone number.

## Save or search

Search matches titles, senders and message text. **Save encrypted copy** creates a snapshot using AES-256-GCM and a password-derived key (PBKDF2-HMAC-SHA256, 600,000 iterations, random salt). Use a private location and a unique password of at least 12 characters. Keep it safe. There is no recovery or autosave. **Open saved session** opens a read-only copy from the disconnected screen. A saved copy excludes server credentials, pairing keys and reply tokens. Delete saved files separately when you no longer need them.

## Verification

The earlier device trial confirmed incoming previews. Synthetic tests exercise unread counts, expired replies, credential rejection, resuming both sides of a staged WSS pairing after a receiver restart and connection loss during a request. The Mac-only notification test is independent of the phone. A real Google Messages notification reply, Android Keystore restoration and the carrier route still need verification on the Galaxy.

## What arrives

The companion reads [MessagingStyle entries](https://developer.android.com/reference/android/app/Notification.MessagingStyle.Message) timestamped since sharing began. It never queries a message database or fetches earlier alerts. Muted, missing, redacted, nonstandard and media-only notifications may yield nothing. SMS, MMS and RCS cannot reliably be distinguished from this information. Mac conversations are labeled as previews. Group titles and sender names come from Android. Notification shortcuts or notification keys are hashed to group previews. Reposted alerts are deduplicated using a digest of their fields and occurrence number, not a Google Messages ID. Android can reuse keys or rewrite previews, so groups may split or combine and duplicate detection is approximate.

There is no replay guarantee, automatic persistence or attachment transfer. A disconnect, sleep, changed IP address, process termination, Android background restrictions or a full queue may lose previews. The Mac can keep showing paired after a phone disconnect because preview-only sessions have no heartbeat. Use the test button to check connectivity.

## Privacy and session lifetime

In local mode the Mac listens on a private IPv4 address. The private one-use QR expires in five minutes. Temporary pairing pins an exact TLS certificate and ends after eight hours or process exit. **Remember this Galaxy** pins the Mac public key instead. The TLS 1.3 certificate renews under that key. The endpoints use a fresh random challenge and an operation-specific HMAC for every new connection. The command channel reconnects with fresh authentication after eight hours. Pair again if the original local IP or port is no longer available.

The Mac saves the pairing, including any server settings and key, in a device-local Keychain item. The Galaxy uses an Android Keystore key to encrypt its pairing and keeps the preview and messaging preferences. The service attempts to reconnect when Android permits. After a reboot, force stop or permission change, reopen the companion and check both switches. Direct SMS requires a new opt-in after the phone process restarts. Use **Forget Galaxy and clear** on the Mac and **Disconnect** on the phone to remove each device’s credentials. Revoke notification access separately in Android Settings.

The Mac keeps the latest 5,000 messages in memory, evicting older entries as needed. Quitting clears that inbox. Saved encrypted copies are separate and omit thumbnails, credentials and reply actions. Messages are capped at 4,096 UTF-8 bytes per preview. The phone queue holds at most 40 waiting items. Pausing clears pending deliveries, but an in-flight delivery can finish. Neither disconnect nor quit removes phone messages.

## Build and verify

Run `./scripts/relay test` and `./scripts/android test` from the repository root. The second command builds and verifies the APK, then exercises the companion's Java TLS code against a direct Go receiver and a loopback broker with synthetic inputs. Requirements include JDK 17+ with javac and keytool, Android platform android-37.0 and build tools 36.0.0. Override JAVA_HOME and ANDROID_HOME if needed. On the development Mac the script finds the existing DataGrip Java runtime and Android SDK. The first build downloads [ZXing core 3.5.4](https://github.com/zxing/zxing) from Maven Central and verifies its checksum. ZXing is Apache-2.0 licensed. Review redistribution notices before release.

Keep the development signing key in ignored build storage. Removing it can require uninstalling a previous debug build before reinstalling. This prototype has no production signing or distribution setup. Android camera handling uses the legacy Camera API and still needs verification on the Galaxy S24 FE.
