# Google Messages pairing trial

**What this tests** — Whether the owner can use Google’s normal browser pairing flow in a separate Chrome Guest window on this Mac. Only Chrome can see the real inbox. The Swift inbox and simulated replies remain disconnected from the phone. A successful web trial cannot establish that Relay can authenticate or synchronize natively.

![Relay browser trial](pairing.png)

## Owner checklist

1. On the Galaxy S24 FE, check that Google Messages is already the default SMS app and RCS is connected. Leave settings unchanged. In **Google Messages → account menu → Device pairing**, identify existing computers so you can recognize the new one. Stop if you cannot distinguish them.
2. In Relay choose **Demo → Google Messages Web Test…**. Review both checks and select **Open Chrome Guest** only when ready. Another computer or web session may pause. Prior to launch you can close the sheet to cancel.
3. Look for **Guest** and **messages.google.com** in the new Chrome window. If Guest mode is missing, an existing account appears, or the browser asks to weaken security, stop and quit the test copy of Chrome. Only sign in on Google’s own sign-in pages. Use the same account as the phone. Approve only the emoji that matches your screen. Never share cookies, screenshots, codes or account details.
4. The web app has real messaging controls. Look for one familiar conversation in the list. Avoid opening it, typing or sending. The only useful observations are whether pairing worked, whether a known thread appeared, and whether another session paused.
5. On your phone, unpair **only the new test entry** from Device pairing. If the entry is unclear, stop before removing anything. Quit the test Chrome instance with ⌘Q. Check the list on the phone even if pairing timed out. Reopen your usual Google Messages tab to resume it and follow [Google’s instructions](https://support.google.com/messages/answer/7611075?hl=en) if asked to pair again.

## Why this is a browser trial

Google [may reject embedded browsers](https://support.google.com/accounts/answer/7675428?hl=en) and [prohibits developer-controlled embedded agents for Google OAuth](https://developers.google.com/identity/protocols/oauth2/policies). The [published Google OAuth scopes](https://developers.google.com/identity/protocols/oauth2/scopes) reviewed on 14 December 2026 did not identify a personal Google Messages inbox grant. An ephemeral system sign-in session would still require a supported grant and redirect. The [upstream bridge](https://docs.mau.fi/bridges/go/gmessages/authentication.html) expects Google account cookies. Its [final pairing request](https://github.com/mautrix/gmessages/blob/v0.2611.0/pkg/libgm/pair_google.go#L547-L550) explicitly warns about undocumented access. [Google API terms, section 2](https://developers.google.com/terms) require documented access methods. No suitable authorization was established. Native pairing remains disabled.

## Isolation and limitations

The app checks the Google Chrome signature and bundle ID at the standard Applications location. The separate launcher requests [Guest mode](https://support.google.com/chrome/answer/6130773?hl=en) with a fresh, private [user data directory](https://chromium.googlesource.com/chromium/src/+/main/docs/user_data_dir.md) and a fixed Messages URL. There is no browser inspection, cookie transfer, remote debugging, page scripting or fallback to the default browser. Only a process exit status reaches Swift. The launcher cannot validate the visible Guest indicator or detect a phone approval. Chrome policies can affect launch behavior.

Google may cache recent conversations in the browser. The launcher requests temporary storage on disk, waits for the test Chrome process to exit and removes only its own directory. Quitting Relay alone does not end the browser session. Interrupted cleanup, a forced shutdown or a browser crash may leave data behind. This is neither guaranteed secure erasure nor remote revocation. Browser sign-in and phone approval are never part of automated tests.

## Evidence so far

| Check | Status |
| --- | --- |
| Installed Chrome signature, app signing, setup UI and consent gates | Verified locally |
| Fixed destination, unique temporary directory, cleanup on normal exit and launch failure | Verified with a fake browser process function |
| One-page native metadata projection | Verified against synthetic pinned protobufs. Only SMS, RCS and unknown counts plus cursor presence leave the projection. |
| Guest launch, sign-in and web conversation visibility | Owner confirmed conversations appeared in Chrome. Relay received no session or messages. |
| Session contention and removal | Unverified |
| Native sign-in and live inbox | Blocked pending a supported authorization path |
| Actual history depth, archived threads, media and two-way delivery | Untested |
