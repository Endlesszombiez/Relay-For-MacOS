# Relay for macOS

Relay is a native SwiftUI Mac inbox with an Android companion. Pair on local Wi-Fi or use a [self-hosted Docker server over 5G](docs/server.md). Use **⌘N** to compose by number or choose a Mac contact. Review Google Messages drafts on your phone, opt in to direct SMS where available, or reply through supported live Google Messages alerts. [Set up your Galaxy](docs/galaxy.md) for the first test.

Search the current session or open a password-encrypted copy you saved. Historical Google Messages conversations and attachments do not transfer. Google Messages determines whether a draft can use RCS.

![Galaxy connection screen](docs/galaxy.png)

**Explore sample inbox** opens a separate offline demo with six simulated conversations. Use sample text only. The earlier [Chrome Guest test](docs/pairing.md) is under Demo → Google Messages Web Test in sample mode. It does not transfer messages to Relay.

## Docker server

Remote connections default to `wss://messages.thecolony.cloud/relay` on port 443. The [Compose stack](compose.yaml) includes an optional [dedicated Cloudflare Tunnel connector](docs/server.md#dedicated-cloudflare-tunnel). It reaches `http://relay:8180` over the private Docker network. Local staging and raw TCP still work without a Cloudflare account. After the first successful [GitHub Actions build](.github/workflows/relay-server.yml), pull the Linux AMD64 or ARM64 image with `docker pull ghcr.io/endlesszombiez/relay-server:latest`. [Server setup](docs/server.md) covers private package login, Compose, pairing keys and local builds.

## Build and run

Use a Mac with Xcode's Swift 6 toolchain, the macOS SDK and Go 1.26 or later. Swift Package Manager builds the window and core. The script packages the app, embeds three helpers, signs the bundle and its helpers ad hoc and checks the signatures. No Apple Developer account is needed.

From the repository root, on Apple silicon, run the following. Skip setup if Go is already installed.

```sh
./scripts/relay setup
./scripts/relay run
# To build the Android companion and run the Java-to-Go test
./scripts/android test
```

Setup downloads the checksum-pinned official Go 1.27.5 arm64 archive into ignored local build storage. It leaves the system installation alone. For a build without launching, run `./scripts/relay build`. To reopen the built demo offline, run `open .build/Relay.app`. Launch the bundle so Swift can find its nested helper. Quit the previous instance before rebuilding. The optional build variables `RELAY_DISPLAY_NAME` and `RELAY_BUNDLE_ID` default to `Relay` and `local.relay.mac.demo`.

The deployment target is macOS 14 for SwiftUI Observation. Development was on Apple silicon with macOS 27.2, Xcode 27.2, SDK 27.2, Swift 6.4.2 and Go 1.27.5. Earlier systems and Intel Macs have not been tested. Code signing was available, but no personal identity is selected.

## Try the failure cases in the sample inbox

1. Open **Trail crew** and click **Load earlier messages**. Five rows become ten despite a page overlap and a repeated live event. Two identical “Yes!” messages at the same time have different IDs and both remain.
2. Type a sample reply and press Return. Its event and acknowledgement produce one bubble. Type a second draft, then use **Demo → Interrupt Helper**. The app restarts the process, fetches the newest page and retains older messages, the reply and the unsent draft.
3. Use **Demo → Pause Helper** to stay offline. Replies are disabled until **Reconnect**. Nothing is sent on reconnect.
4. **Nora Ellis** shows unavailable MMS media. In **Archived → Clay studio**, load earlier messages to trigger the [partial-history warning](docs/partial.png). The sidebar filters conversation and participant names only.

## Test

```sh
./scripts/relay test
```

This rebuilds the bundle, verifies Go modules, runs the Go race tests and the offline upstream probes, then runs Swift Testing against the actual bundled helper. The first test run needs access to the Go module registry. Tests use synthetic data and require no credentials. To run suites separately after building, use

```sh
export PATH="$PWD/.build/tools/go/bin:$PATH"
(cd bridge && go test -mod=readonly -race ./...)
RELAY_TEST_HELPER="$PWD/.build/Relay.app/Contents/Helpers/relay-bridge" swift test
```

For an offline smoke test on the development Mac, quit Relay and launch the built app with network access denied for that process and its child.

```sh
/usr/bin/sandbox-exec -p '(version 1)(allow default)(deny network*)' .build/Relay.app/Contents/MacOS/Relay
```

## Scope and next decision

[The plan](RELAY_PLAN.md) covers one Mac, one Galaxy S24 FE and one account. The [feasibility review](docs/feasibility.md) explains why direct Google account pairing is blocked and what the first owner-approved trial would measure. The owner confirmed receipt of a real preview. Physical SMS, reply, draft and cellular trials are still pending. There is no automatic outbox or background history import. No release license or publication decision has been made.

The [pipe contract](docs/protocol.md) connects Swift in `macos/RelayCore` to the synthetic source in `bridge/internal/demo`. Only the offline probe package imports the pinned Google Messages library. None of the bundled helpers includes it.
