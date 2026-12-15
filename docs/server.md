# Relay server for 5G

Relay for Mac 0.5.0 and Relay Companion 0.4 support **Server · 5G** over `wss://messages.thecolony.cloud/relay` (port 443). Cloudflare accepts public WSS on port 443. The Docker origin listens for private HTTP upgrades on port 8180. Both devices initiate outbound connections. The existing **Local Wi-Fi** mode still works directly without Docker. For a private TCP broker, explicitly enter `host:8443` on the Mac. WSS never falls back to TCP.

## Stage before routing traffic

The public endpoint will need the updated server, the new Compose settings and a separate, deliberate Cloudflare route change. The following tests use loopback only. They require no production key, public DNS change or real messages.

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

3. For the remote route, use the [hostname instructions below](#route-only-messagesthecolonycloud). No inbound router port or public Docker port is necessary with an existing Cloudflare Tunnel. For a separate private TCP setup, bind only to the intended private interface and use its reachable host and TCP port.

4. Transfer `RELAY_KEY` privately to your Mac. Select **Server · 5G**, verify the endpoint, enter the 64 hexadecimal characters and choose **Create pairing code**. The QR carries the endpoint and the phone's scoped credential. It expires in five minutes. Keep it private and rescan after changing transports.

5. On the Galaxy turn off Wi-Fi to test mobile data. Scan the QR with Relay Companion and tap **Send a test to the Mac**. Confirm the new count and timestamp in the Mac sidebar. No SMS is sent. For a second test choose **Allow Mac messaging**, leave direct SMS off and use **⌘N → Google Messages draft**. Discard the draft on the phone. Enable notification sharing only if you want alerts and reply actions.

6. Leave Relay running on the Mac. The session lasts up to eight hours. If mobile data changes, the phone will try to reconnect while Mac messaging is enabled. Repeat the connection test after a network change. A failed preview can be lost. Check your phone before repeating a request whose result is unknown.

## Route only messages.thecolony.cloud

These are rollout instructions for the existing hostname. Staging does not apply them. Save the current route for rollback. Keep the current DNS, router ports, unrelated hostnames and catch-all rules unchanged.

1. In the existing [Cloudflare Tunnel published application](https://developers.cloudflare.com/tunnel/reference/origin-parameters/), scope the route to **`messages.thecolony.cloud`** and the exact path **`^/relay$`**. Point its service at the private **HTTP** listener. When `cloudflared` runs on the Docker host use `http://127.0.0.1:8180` (or the selected host port). If `cloudflared` runs in another container on a shared private Docker network, use `http://relay:8180` with the correct service name or network alias. Container loopback refers to that container alone.
2. Preserve the request path and [WebSocket upgrade](https://developers.cloudflare.com/network/websockets/). Keep HTTP/1.1 to the origin. Avoid login redirects or interactive challenges on this native endpoint. The broker checks authentication after the upgrade. Port 8443 speaks the existing server-first binary protocol and cannot handle an HTTP upgrade.
3. For locally managed tunnels, the matching entry below belongs inside the existing `ingress` list, ahead of broader rules. Replace the old Relay mapping for that hostname. Retain all unrelated routes and the existing final fallback. For dashboard-managed tunnels use the equivalent hostname, path, service type and URL fields instead of replacing the entire configuration.

   ```yaml
   - hostname: messages.thecolony.cloud
     path: ^/relay$
     service: http://127.0.0.1:8180
   ```

4. The built-in listener serves HTTP on a private hop. Use a verified HTTPS origin proxy if that hop must cross an untrusted network. Set the origin service to its HTTPS address, configure `originServerName` to match its certificate and use `caPool` for a private CA. Keep `noTLSVerify` false. Both clients verify the public WSS certificate and hostname. The Mac's QR-pinned TLS session remains inside the WebSocket.
5. After a separately approved rollout, watch the logs while generating a QR and running **Send a test to the Mac**. Expect `transport=websocket`, authenticated Mac and phone events, a matched tunnel and the Mac test receipt. An HTTP 101 alone confirms only the upgrade. If rollout fails, restore the saved route for this hostname and keep local Wi-Fi available.

## Wire protocol and recovery

- The in-process HTTP handler accepts WebSocket upgrades only at `/relay` without a query. It never dials another server. The first binary payload is the broker's fresh 32-byte challenge. The client responds with the existing 65-byte role, room ID and HMAC proof. The Mac verifies a 32-byte acknowledgement. Both parties receive the one-byte match signal before the phone initiates QR-pinned TLS 1.3 with the Mac. The pre-authentication challenge provides no access to message traffic.
- Binary messages form a continuous stream. The existing fixed fields, length prefixes, control opcodes and TLS records can cross WebSocket boundaries. Text messages are rejected. Each WebSocket message is limited to 64 KiB, read-ahead and forwarding use 16 KiB buffers, and the broker shares its admission limit across transports.
- The origin pings every 20 seconds with an 8-second pong timeout. The inner control channel also exchanges heartbeats. After disconnection, the waiting Mac registration and the active phone messaging channel use exponential backoff capped at 30 seconds. Initial connection failures are reported to the user. New channels get new IDs. A lost acknowledgement leaves the outcome unknown. Check the Galaxy before manually retrying. No in-flight messages are replayed.

## Publishing and updates

The workflow runs server tests and starts the container with a temporary key for its health check. Pull requests only verify the build. Changes to the server, Compose files or workflow on `main` publish `latest`. Pushing a tag such as `v0.4.0` publishes that exact tag and leaves `latest` unchanged. Published builds also have a `sha-<full-commit-id>` tag. To rebuild manually, select **Actions → Relay server image → Run workflow** on `main`. The publish job uses GitHub's built-in token with package write permission. No personal access token or server key belongs in the workflow.

To update the server, keep the same `RELAY_KEY` and `RELAY_BIND`. Run `docker compose pull && docker compose up -d`. To select a specific build, set `RELAY_TAG` to an existing version or commit tag in the shell or Compose environment file first. Replacing the running container interrupts active connections.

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
- The server authenticates each connection with a fresh random challenge and HMAC-SHA256. The Mac gets a random room and derives a phone credential scoped to that room. Only the Mac can register a waiting socket. The QR also pins an ephemeral TLS 1.3 certificate and contains a one-time invitation. Pairing credentials, previews, reply actions and messages travel inside that encrypted connection. The server sees addresses, a random room identifier, timing and traffic sizes. It has no message database, offline queue or destination dialing feature.
- The server is a non-root, read-only container with 128 connection slots. The test command in the full repository, `./scripts/server-test`, uses a disposable key and random loopback ports on a local Docker engine. It requires Compose with support for `!override`, plus the Android and Go build prerequisites. It sends synthetic data only.
