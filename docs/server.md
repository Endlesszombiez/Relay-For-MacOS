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

1. Use a current Docker Engine with Compose v2 or later and OpenSSL. Copy the Compose file into its own directory, extract the server bundle or use the repository root. Run the following from the directory containing `compose.yaml` as a non-root user with access to Docker. The key is for this server only. The script creates a new key only when one does not exist.

   ```sh
   umask 077
   if [ ! -e relay.key ]; then openssl rand -hex 32 > relay.key; fi
   chmod 600 relay.key
   export RELAY_UID="$(id -u)" RELAY_GID="$(id -g)"
   export RELAY_BIND=127.0.0.1
   docker compose pull
   docker compose up -d
   docker compose ps
   ```

2. Wait for the health check. The default binding is loopback only. To let both devices connect, set `RELAY_BIND` to the host's reachable network interface IPv4 address and run `docker compose up -d` again in the same shell. For example, with an existing private VPN, choose its address. Use an address actually assigned to the host. Keep the same UID, GID and bind settings on subsequent updates. Compose can load them from a private `.env` beside the YAML. Never put the key in that file. If the host uses UID remapping, make sure the container user can read the mounted secret.

3. Permit **TCP 8443** only where needed at the host and upstream firewall. For a VPS, restrict access to trusted networks when possible. The service uses a binary TCP protocol. An HTTP proxy or HTTPS URL will not work. The host needs no web server or public certificate. For hosts behind carrier NAT use a reachable VPS or a private VPN. A public endpoint exposes traffic metadata and can be disrupted by connection floods. This is an unaudited personal prototype.

4. Transfer the contents of `relay.key` to your Mac privately, for example using your password manager. In Relay choose **Server · 5G**, enter your hostname or IPv4 address with port (for example `relay.example.com:8443`) and the 64 hexadecimal characters. Choose **Create pairing code**. Keep the QR private. It expires in five minutes. Neither the server key nor the pairing is saved in Relay settings.

5. On the Galaxy turn off Wi-Fi to test mobile data. Scan the QR with Relay Companion and tap **Send a test to the Mac**. Confirm the new count and timestamp in the Mac sidebar. No SMS is sent. For a second test choose **Allow Mac messaging**, leave direct SMS off and use **⌘N → Google Messages draft**. Discard the draft on the phone. Enable notification sharing only if you want alerts and reply actions.

6. Leave Relay running on the Mac. The session lasts up to eight hours. If mobile data changes, the phone will try to reconnect while Mac messaging is enabled. Repeat the connection test after a network change. A failed preview can be lost. Check your phone before repeating a request whose result is unknown.

## Publishing and updates

The workflow runs server tests and starts the container with a temporary key for its health check. Pull requests only verify the build. Changes to the server, Compose files or workflow on `main` publish `latest`. Pushing a tag such as `v0.4.0` publishes that exact tag and leaves `latest` unchanged. Published builds also have a `sha-<full-commit-id>` tag. To rebuild manually, select **Actions → Relay server image → Run workflow** on `main`. The publish job uses GitHub's built-in token with package write permission. No personal access token or server key belongs in the workflow.

To update the server, keep the original UID, GID, bind address and secret file. Run `docker compose pull && docker compose up -d`. To select a specific build, set `RELAY_TAG` to an existing version or commit tag in the shell or Compose environment file first. Replacing the running container interrupts active connections.

### Build from source

To run before the first publish or test local edits, use the repository or the full server bundle. Complete the key and environment setup above. Replace the pull and start commands with the following in a Linux or macOS shell. Keep the same Compose files for later commands on that instance.

```sh
export COMPOSE_FILE=compose.yaml:compose.build.yaml
docker compose up --build -d
```

## Operation and privacy

- Run `docker compose logs --tail 20 relay` to check startup errors. Check the host's port and firewall if pairing times out. Use automatic time on both devices. Check the secret file is readable by the configured UID if the service restarts. The server reads the file at startup.
- Stop with `docker compose down`. To rotate the secret, stop the service, generate a fresh 32-byte hex key with restrictive permissions, start again and pair using the new key. Remove old copies. Keep the key out of source control, Docker build contexts and support requests.
- The server authenticates each connection with a fresh random challenge and HMAC-SHA256. The Mac gets a random room and derives a phone credential scoped to that room. Only the Mac can register a waiting socket. The QR also pins an ephemeral TLS 1.3 certificate and contains a one-time invitation. Pairing credentials, previews, reply actions and messages travel inside that encrypted connection. The server sees addresses, a random room identifier, timing and traffic sizes. It has no message database, offline queue or destination dialing feature.
- The server is a non-root, read-only container with 128 connection slots. The test command in the full repository, `./scripts/server-test`, uses a disposable key and a random loopback port on a local Docker engine. It requires Compose with support for `!override`, plus the Android and Go build prerequisites. It sends synthetic data only.
