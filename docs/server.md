# Relay server for 5G

Use **Server · 5G** when the Mac and Galaxy are on different networks. Both apps make outbound TCP connections. The Docker host must be reachable from both devices, for example through a private VPN on your phone and Mac, or via a publicly reachable VPS. No inbound port is required on either device. **Local Wi-Fi** still works without a server.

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

2. Wait for the health check. The default binding is loopback only. To let both devices connect, set `RELAY_BIND` to a reachable IPv4 address assigned to the Docker host, such as its private VPN address, and run `docker compose up -d` again.

3. Permit **TCP 8443** only where needed at the host and upstream firewall. For a VPS, restrict access to trusted networks when possible. The service uses a binary TCP protocol. An HTTP proxy or HTTPS URL will not work. The host needs no web server or public certificate. For hosts behind carrier NAT use a reachable VPS or a private VPN. A public endpoint exposes traffic metadata and can be disrupted by connection floods. This is an unaudited personal prototype.

4. Transfer the value of `RELAY_KEY` to your Mac privately, for example using your password manager. In Relay choose **Server · 5G**, enter your hostname or IPv4 address with port (for example `relay.example.com:8443`) and the 64 hexadecimal characters. Choose **Create pairing code**. Keep the QR private. It expires in five minutes. Neither the server key nor the pairing is saved in Relay settings.

5. On the Galaxy turn off Wi-Fi to test mobile data. Scan the QR with Relay Companion and tap **Send a test to the Mac**. Confirm the new count and timestamp in the Mac sidebar. No SMS is sent. For a second test choose **Allow Mac messaging**, leave direct SMS off and use **⌘N → Google Messages draft**. Discard the draft on the phone. Enable notification sharing only if you want alerts and reply actions.

6. Leave Relay running on the Mac. The session lasts up to eight hours. If mobile data changes, the phone will try to reconnect while Mac messaging is enabled. Repeat the connection test after a network change. A failed preview can be lost. Check your phone before repeating a request whose result is unknown.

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

The updated server writes timestamped events to standard error. Look for `msg=listening port=8443` at startup. Use the `id` field to follow a socket until the container restarts. An external connection logs immediately. Loopback health checks stay quiet.

| Log event | Meaning |
| --- | --- |
| No new `connected` event | Verify the running image includes logging. Check the DNS record, TCP forwarding, firewall and `RELAY_BIND`. The default loopback binding is only reachable locally. |
| `connected` | The broker accepted a TCP socket. Any client can generate this event. |
| `handshake_failed` | The handshake timed out, closed early or used a different protocol. Check the stage and reason. |
| `auth_failed` with `role=mac` | The server received a Mac authentication attempt. Compare the Mac key with the running container's `RELAY_KEY` privately. |
| `authenticated` followed by `waiting_for_phone` | The Mac authenticated. A new waiting socket every 45 seconds is normal. |
| `auth_failed` with `role=phone` | Check that the phone scanned the current QR and both devices reach the same server. |
| `match_failed` with `no_waiting_mac` | The phone authenticated but no Mac was available for that session. |
| `tunnel_open` and `tunnel_closed` | The broker matched two sockets. Many operations use short connections. These events do not confirm message delivery. |

Relay sends the first 32 bytes immediately after TCP connects. A proxy waiting for an HTTPS request can leave both sides waiting. [Cloudflare's standard proxy treats port 8443 as HTTPS](https://developers.cloudflare.com/fundamentals/reference/network-ports/). For Relay, use a private VPN address, a direct DNS-only hostname with appropriate firewall rules, or a proxy configured for raw TCP. A public DNS-only record reveals the origin address.

Connection logs record timing, socket numbers, roles and fixed status codes. They omit IP addresses, key material, room identifiers, phone numbers and message content. Limit access to the logs since they show activity times.

## Operation and privacy

- Run `docker compose logs --tail 20 relay` to check startup errors. Check the host's port and firewall if pairing times out. Use automatic time on both devices. If the service restarts, verify that `RELAY_KEY` contains exactly 64 hexadecimal characters.
- Stop with `docker compose down`. To rotate the secret, replace `RELAY_KEY` with a new value from `openssl rand -hex 32`, run `docker compose up -d` and pair using the new key. Remove old copies. Keep the key out of source control, Docker build contexts and support requests.
- The server authenticates each connection with a fresh random challenge and HMAC-SHA256. The Mac gets a random room and derives a phone credential scoped to that room. Only the Mac can register a waiting socket. The QR also pins an ephemeral TLS 1.3 certificate and contains a one-time invitation. Pairing credentials, previews, reply actions and messages travel inside that encrypted connection. The server sees addresses, a random room identifier, timing and traffic sizes. It has no message database, offline queue or destination dialing feature.
- The server is a non-root, read-only container with 128 connection slots. The test command in the full repository, `./scripts/server-test`, uses a disposable key and a random loopback port on a local Docker engine. It requires Compose with support for `!override`, plus the Android and Go build prerequisites. It sends synthetic data only.
