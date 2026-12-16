# Relay server for 5G

Relay for Mac 0.7.0 and Relay Companion 0.6 support **Server · 5G** over `wss://messages.thecolony.cloud/relay` (port 443). Cloudflare accepts public WSS on port 443. The Docker origin listens for private HTTP upgrades on port 8180. Both devices initiate outbound connections. The existing **Local Wi-Fi** mode still works directly without Docker. For a private TCP broker, explicitly enter `host:8443` on the Mac. WSS never falls back to TCP.

## Stage before routing traffic

Leave `COMPOSE_PROFILES` and `RELAY_TUNNEL_TOKEN` unset while staging locally. The default stack runs only Relay. Connecting a dedicated Tunnel and moving the public hostname are separate steps. The following tests use loopback only. They require no production key, public DNS change or real messages.

- From the full repository, run `./scripts/relay test`, then `RELAY_TEST_KEEPALIVE=1 ./scripts/android test`. The second command uses the companion's Java code on the JVM. A local HTTPS reverse proxy stands in for Cloudflare and forwards to a private HTTP origin. Only the test processes trust the test certificate. The tests also check rejection before trusting that certificate.
- With Docker available, run `RELAY_TEST_KEEPALIVE=1 ./scripts/server-test` for a disposable Compose project with random loopback ports and a temporary key. The tests cover direct Wi-Fi, the raw broker and WSS through the staged edge. Do not reuse a production key. The image workflow separately checks HTTP 101, the greeting and authenticated synthetic traffic against the built container.
- For a separate staging stack on the same host, use a different project name and loopback host ports. For example, use `RELAY_WS_PORT=18180`, `RELAY_TCP_PORT=18443` and `RELAY_BIND=127.0.0.1` with a new key. Keep the staging project off the production tunnel. Confirm the log entries for both listeners before a rollout.

## Pull the GitHub image

The [Relay server image workflow](https://github.com/Endlesszombiez/Relay-For-MacOS/actions/workflows/relay-server.yml) publishes Linux AMD64 and ARM64 builds to `ghcr.io/endlesszombiez/relay-server`. Use the repository's `compose.yaml` on your Docker host. It defaults to `latest` and requires no source checkout.

After the first successful publish, try the following command.

```sh
docker pull ghcr.io/endlesszombiez/relay-server:latest
```

GitHub [defaults new container packages to private](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry). For a private package, run `docker login ghcr.io -u YOUR_GITHUB_USERNAME` on the Docker host before pulling. At the password prompt use a classic personal access token with `read:packages` from an account with package access. This login is separate from the Relay pairing key. Public packages support anonymous pulls.

## Set up on your Docker host

1. Use Docker Compose v2 or later. Put `compose.yaml` in its own directory or use the server bundle. Set **`RELAY_KEY`** in your deployment environment or in a private `.env` beside the Compose file. Generate a random 64-character hexadecimal key with `openssl rand -hex 32`. If you already have a key, reuse its value. For a fresh installation, these commands fill in [`.env.example`](../.env.example) without displaying the key or replacing an existing `.env`.

   ```sh
   umask 077
   if [ ! -e .env ]; then
     awk '/^RELAY_KEY=$/ {next} {print}' .env.example > .env
     printf 'RELAY_KEY=' >> .env
     openssl rand -hex 32 >> .env
   fi
   docker compose config --quiet
   docker compose pull
   docker compose up -d
   docker compose ps
   ```

   For a deployment manager such as Portainer, enter `RELAY_KEY` and its value directly in the stack environment. No key file or volume is required. Keep the value private. Docker inspection and expanded Compose configuration can reveal it. Use `docker compose config --quiet` to validate without printing it.

   **Upgrading from a file** — Set `RELAY_KEY` to the 64 characters from your existing `relay.key`, remove `RELAY_KEY_FILE` from your settings, and deploy the new Compose file and updated image together. The server still accepts the old mounted secret when the variable is absent for compatibility with older Compose deployments. An explicitly empty or malformed value fails.

2. For an existing deployment, update the image and Compose file together. Set `RELAY_WS_PORT=8180` in the stack environment or remove the override to use the default. Recreate the container so Docker applies the port mapping. Confirm the container is healthy and the logs list the WebSocket origin on 8180 and raw TCP on 8443. Both host mappings default to loopback. Leave them private for Tunnel. `RELAY_BIND` and `RELAY_TCP_PORT` affect only the raw TCP mapping. If replacing an older configuration, check for a leftover `RELAY_BIND=0.0.0.0` before starting.

3. For a connector in this stack, follow [Dedicated Cloudflare Tunnel](#dedicated-cloudflare-tunnel), then [route the hostname](#route-only-messagesthecolonycloud). No inbound router port or public Docker port is necessary with an existing Cloudflare Tunnel. For a separate private TCP setup, bind only to the intended private interface and use its reachable host and TCP port.

4. Transfer `RELAY_KEY` privately to your Mac. Select **Server · 5G**, verify the endpoint, enter the 64 hexadecimal characters and choose **Create pairing code**. The QR carries the endpoint and the phone's scoped credential. It expires in five minutes. Keep it private and rescan after changing transports.

5. On the Galaxy turn off Wi-Fi to test mobile data. Scan the QR with Relay Companion and tap **Send a test to the Mac**. Expand **Paired via server** in the Mac sidebar to confirm the new count and timestamp. No SMS is sent. For a second test choose **Allow Mac messaging**, leave direct SMS off and use **⌘N → Google Messages draft**. Discard the draft on the phone. Enable notification sharing only if you want alerts and reply actions.

6. Leave Relay running on the Mac. With [remembered pairing](galaxy.md#privacy-and-session-lifetime), closing the window keeps Relay active and reopening after quit restores the connection. A temporary pairing lasts up to eight hours. If mobile data changes, the phone will try to reconnect while Mac messaging is enabled. Repeat the connection test after a network change. A failed preview can be lost. Check your phone before repeating a request whose result is unknown.

## Dedicated Cloudflare Tunnel

The optional `cloudflared` service runs alongside Relay on the project's default Docker network. It waits for Relay to become healthy and publishes no host ports. Its health check queries its own loopback readiness endpoint. A healthy connector confirms connectivity to Cloudflare. Test the public route separately.

1. In Cloudflare **Networking → Tunnels**, create a new remotely managed tunnel for Relay. Leave the public hostname unassigned during staging. Copy the [Tunnel token](https://developers.cloudflare.com/tunnel/reference/tunnel-tokens/) privately. Reusing the token from a shared tunnel would add a replica that could receive traffic for other services.
2. In Portainer, use the updated [compose.yaml](../compose.yaml) in the Relay stack. Keep your existing `RELAY_KEY`. Add the following two stack environment variables, replacing the placeholder with the token value alone. With Docker Compose, set them in the private `.env` file instead.

   ```dotenv
   COMPOSE_PROFILES=cloudflared
   RELAY_TUNNEL_TOKEN=<dedicated Relay tunnel token>
   ```

   Compose passes the token to the connector as `TUNNEL_TOKEN` and the pairing key to Relay as `RELAY_KEY`. Keep both out of source control, screenshots and logs. Docker inspection and expanded Compose output can reveal them.

3. Update the stack in Portainer or run the commands below. Confirm that **both** services appear and become healthy. If your Portainer installation ignores [Compose profiles](https://docs.docker.com/compose/how-tos/profiles/), remove just the `profiles: [cloudflared]` line in its stack editor with the token already set. This makes the connector start unconditionally in that stack.

   ```sh
   docker compose config --quiet
   docker compose config --services
   docker compose pull
   docker compose up -d
   docker compose ps
   docker compose logs --tail 30 cloudflared
   ```

4. To disable the bundled connector, remove its container with `docker compose --profile cloudflared rm -sf cloudflared` before clearing the two variables. In Portainer remove the connector service from the deployed stack and remove its orphaned container. Keep the Relay key unchanged.

## Route only messages.thecolony.cloud

Save the existing route and DNS target for rollback. A dedicated tunnel has a different tunnel ID. Starting its connector does **not** transfer a hostname from another tunnel. Moving the existing hostname and its proxied DNS target is a separate production change. Leave unrelated hostnames, the shared connector, catch-all rules and router ports untouched.

1. At cutover, move only `messages.thecolony.cloud` to the dedicated tunnel. Replace the old mapping for that hostname and ensure its proxied DNS record targets the new tunnel. Avoid duplicate records. For the [published application](https://developers.cloudflare.com/tunnel/reference/origin-parameters/), use these settings.

   | Field | Value |
   | --- | --- |
   | Hostname | `messages.thecolony.cloud` |
   | Path | `^/relay$` |
   | Service type | HTTP |
   | Service URL | `relay:8180` |
   | Mac endpoint | `wss://messages.thecolony.cloud/relay` |

2. The private origin is **`http://relay:8180`**. Docker resolves the service name inside the stack. A host port override such as `RELAY_WS_PORT=18180` leaves that internal address unchanged. Inside the connector, `127.0.0.1` points to the connector itself. Port 8443 expects the raw Relay protocol. An HTTP or TLS request there can produce `transport=tcp reason=unexpected_protocol` before authentication.
3. Preserve the request path and [WebSocket upgrade](https://developers.cloudflare.com/network/websockets/). Keep HTTP/1.1 to the origin. Avoid login redirects or interactive challenges on this endpoint. The public WSS certificate and hostname checks and the inner QR-pinned TLS session remain enabled.
4. If using an external connector instead, leave the profile disabled. A connector running directly on the Docker host can use `http://127.0.0.1:8180` or the selected host port. For an untrusted network hop, use a verified HTTPS proxy with a matching `originServerName`, a `caPool` for a private CA if needed and `noTLSVerify` set to false.
5. Watch the Relay logs while generating a QR and running **Send a test to the Mac**. Expect `transport=websocket`, authenticated Mac and phone events, a matched tunnel and the Mac test receipt. HTTP 101 alone confirms only the upgrade. If rollout fails, restore the saved hostname route and DNS target.

## Wire protocol and recovery

- The in-process HTTP handler accepts WebSocket upgrades only at `/relay` without a query. It never dials another server. The first binary payload is the broker's fresh 32-byte challenge. The client responds with the existing 65-byte role, room ID and HMAC proof. The Mac verifies a 32-byte acknowledgement. Both parties receive the one-byte match signal before the phone initiates QR-pinned TLS 1.3 with the Mac. The pre-authentication challenge provides no access to message traffic.
- Binary messages form a continuous stream. The existing fixed fields, length prefixes, control opcodes and TLS records can cross WebSocket boundaries. Text messages are rejected. Each WebSocket message is limited to 64 KiB, read-ahead and forwarding use 16 KiB buffers, and the broker shares its admission limit across transports.
- The origin pings every 20 seconds with an 8-second pong timeout. The inner control channel also exchanges heartbeats. After disconnection, the waiting Mac registration and the active phone messaging channel use exponential backoff capped at 30 seconds. Initial connection failures are reported to the user. New channels get new IDs. A lost acknowledgement leaves the outcome unknown. Check the Galaxy before manually retrying. No in-flight messages are replayed.

## Publishing and updates

The workflow runs server tests and starts the container with a temporary key for its health check. Pull requests only verify the build. Changes to the server, Compose files or workflow on `main` publish `latest`. Pushing a tag such as `v0.4.0` publishes that exact tag and leaves `latest` unchanged. Published builds also have a `sha-<full-commit-id>` tag. To rebuild manually, select **Actions → Relay server image → Run workflow** on `main`. The publish job uses GitHub's built-in token with package write permission. No personal access token or server key belongs in the workflow.

The connector image is pinned by version and digest in `compose.yaml`. Update both together when upgrading cloudflared. To update the server, keep the same `RELAY_KEY` and `RELAY_BIND`. Run `docker compose pull && docker compose up -d`. To select a specific build, set `RELAY_TAG` to an existing version or commit tag in the shell or Compose environment file first. Replacing the running container interrupts active connections.

### Build from source

To run before the first publish or test local edits, use the repository or the full server bundle. Complete the key and environment setup above. Replace the pull and start commands with the following in a Linux or macOS shell. Keep the same Compose files for later commands on that instance.

```sh
export COMPOSE_FILE=compose.yaml:compose.build.yaml
docker compose up --build -d
```

## See whether a connection reaches Relay

On the Docker host, follow the container logs while clicking **Create pairing code** on the Mac. In Portainer you can also open the Relay container and select **Logs**.

```sh
docker compose logs --follow --since 2m relay
```

The updated server writes timestamped events to standard error. Look for `msg=listening port=8180 protocol=websocket path=/relay` and `msg=listening port=8443 protocol=tcp` at startup. Use the `id` field to follow a socket until the container restarts. An external connection logs immediately. Loopback health checks stay quiet.

| Log event | Meaning |
| --- | --- |
| No new `connected` event | For WSS, check the exact hostname, path, WebSocket upgrade and private origin. For direct TCP, check the binding and forwarding. |
| `connected` | Relay accepted a raw socket or completed a WebSocket upgrade. Check the transport field. |
| `handshake_failed` | The handshake timed out, closed early or used a different protocol. Check the stage and reason. |
| `auth_failed` with `role=mac` | The server received a Mac authentication attempt. Compare the Mac key with the running container's `RELAY_KEY` privately. |
| `authenticated` followed by `waiting_for_phone` | The Mac authenticated. A new waiting socket every 45 seconds is normal. |
| `auth_failed` with `role=phone` | Check that the phone scanned the current QR and both devices reach the same server. |
| `match_failed` with `no_waiting_mac` | The phone authenticated but no Mac was available for that session. |
| `tunnel_open` and `tunnel_closed` | The broker matched two sockets. Many operations use short connections. These events do not confirm message delivery. |

If you see an upgrade error, confirm the origin supports HTTP 101 and the proxy preserves `/relay`. A normal browser navigation does not perform a WebSocket upgrade. If TCP connects but the greeting times out, confirm that you selected the correct transport and port.

Connection logs record timing, socket numbers, roles and fixed status codes. They omit IP addresses, key material, room identifiers, phone numbers and message content. Limit access to the logs since they show activity times.

## Operation and privacy

- Run `docker compose logs --tail 20 relay` to check startup errors. Check the host's port and firewall if pairing times out. Use automatic time on both devices. If the service restarts, verify that `RELAY_KEY` contains exactly 64 hexadecimal characters.
- Stop with `docker compose down`. To rotate the secret, replace `RELAY_KEY` with a new value from `openssl rand -hex 32`, run `docker compose up -d` and pair using the new key. Remove old copies. Keep the key out of source control, Docker build contexts and support requests.
- The server authenticates each connection with a fresh random challenge and HMAC-SHA256. The Mac gets a random room and derives a phone credential scoped to that room. Only the Mac can register a waiting socket. The QR pins the Mac public key for a remembered pairing or the exact TLS certificate for a temporary pairing. It contains a one-time invitation. Pairing credentials, previews, reply actions and messages travel inside that encrypted connection. The server sees addresses, a random room identifier, timing and traffic sizes. It has no message database, offline queue or destination dialing feature.
- The server is a non-root, read-only container with 128 connection slots. The test command in the full repository, `./scripts/server-test`, uses a disposable key and random loopback ports on a local Docker engine. It requires Compose with support for `!override`, plus the Android and Go build prerequisites. It sends synthetic data only.
