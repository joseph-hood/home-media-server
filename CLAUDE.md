# CLAUDE.md

Jellyfin and qBittorrent in Docker Compose for a headless Linux server. README.md is the reference
for settings, maintenance and troubleshooting. This file covers how to work here, and how to guide
someone through setup.

## Rules

- **The repo is public and generic.** Machine-specific values go in `.env`, never in tracked files:
  no IPs, hostnames, usernames, keys or paths from this machine. Personal notes for Claude go in
  `CLAUDE.local.md`, which is gitignored.
- **Secrets:** don't print `.env` or anything in `qbittorrent/config/`. To see which settings
  exist: `sed -E 's/=.*/=<set>/' .env`. Never ask the user to paste a password or key in the chat;
  have them edit `.env` themselves.
- **sudo:** never ask for the password. Give the user the exact command to run in their own terminal.
- **Existing data:** never delete or overwrite `jellyfin/`, `qbittorrent/config/`, `.env` or media
  to fix a problem without asking.
- Don't start downloads until the user has said whether they want a VPN, and if so, step 4 is done.

## Guided setup

When asked to set this up, go one step at a time. Run the checks yourself, stop at each **User**
step until they say it's done, and verify before moving on. If a step is already done, skip it.

### 1. Check the machine

```bash
. /etc/os-release; echo "$PRETTY_NAME"; uname -m; id; free -h; df -h . /srv
docker compose version; docker info --format '{{.ServerVersion}}'
ls -l /dev/dri; ss -tuln | grep -E ':(8096|8080|6881|7359)\b'
```

- Docker missing: **User** installs it from https://docs.docker.com/engine/install/ (not snap).
- "permission denied" from Docker: **User** runs `sudo usermod -aG docker $USER`, then logs out and
  in. Mention that the `docker` group is equivalent to root access.
- A port is taken: pick a free one for `.env` in step 3. Discovery on 7359/udp is fixed.
- Less than 2 GB free: stop, Jellyfin won't start.

### 2. Ask the user

- Where should media live? Default `/srv/media`. If it's a separate drive, it must be mounted and in
  `/etc/fstab` first.
- Will torrents go through a VPN? Which one?

### 3. Configure

**User** creates the media folder if needed:
`sudo install -d -o "$(id -un)" -g "$(id -gn)" /srv/media`

**User** runs `./setup.sh` in their own terminal, because it shows the qBittorrent password only
once. At the pause, they can press Ctrl+C so that `.env` can be edited, then run it again.

Check `.env` (all but `JELLYFIN_API_KEY`), especially `MEDIA_DIR`, `SERVER_IP` and the ports, then
run `docker compose config -q`.

### 4. VPN (skip if not wanted)

1. **User** sets up the VPN on the host. For a Tailscale exit node, always include
   `--exit-node-allow-lan-access=true`, or they can lose SSH access from the LAN. If they are
   connected over SSH, have them schedule an automatic undo first:
   `sudo systemd-run --on-active=5min --unit=vpn-undo "$(command -v tailscale)" set --exit-node=`
   and cancel it once everything works: `sudo systemctl stop vpn-undo.timer`
2. Set `VPN_INTERFACE` in `.env` to the VPN's interface (`ip -br link`).
3. Tell the user the kill switch affects every Docker bridge network on this machine. Then
   **User** runs `sudo bash killswitch.sh`.

### 5. Start and verify

```bash
docker compose up -d
docker compose ps
curl -s -o /dev/null -w '%{http_code}\n' "http://localhost:$(sed -n 's/^JELLYFIN_PORT=//p' .env)/health"
curl -s -o /dev/null -w '%{http_code}\n' "http://localhost:$(sed -n 's/^QBT_WEBUI_PORT=//p' .env)"
docker compose exec qbittorrent curl -s -m 10 https://1.1.1.1/cdn-cgi/trace | grep '^ip='
```

Both should return 200; Jellyfin can take a minute. With a VPN, the last address must be the VPN's,
not the home one. With Tailscale, **User** can also run `sudo bash killswitch.sh test`: it pauses
qBittorrent and turns the exit node off briefly.

### 6. First run in the browser

**User**, with the links from `setup.sh`:

1. Jellyfin: create the account, then add libraries: Movies `/media/movies`, Shows `/media/tv`,
   Music `/media/music`, Books `/media/audiobooks`. Leave real-time monitoring on.
2. qBittorrent: log in as `admin` and change the password.
3. With a GPU: run `docker compose exec jellyfin /usr/lib/jellyfin-ffmpeg/vainfo` and tell them
   which codecs to tick in **Dashboard > Playback > Transcoding** (VA-API, `/dev/dri/renderD128`).
   `VAEntrypointVLD` means decode, `VAEntrypointEncSlice` means encode.
4. Optional, to watch while downloading: create a key in **Dashboard > API Keys** and put it in
   `.env` as `JELLYFIN_API_KEY`. Then run `docker compose up -d`.

### 7. Remote support (optional)

Ask whether anyone needs to reach the server from elsewhere, and who: the user themselves, or someone
with their own Tailscale account. Then follow **Remote support** in README.md, case A or B.

- First check how the user is connected: `echo "$SSH_CONNECTION"`. If the client address is in
  `100.64.0.0/10`, they are on the tailnet, and changing `--ssh` will hang their session. Have them
  use the LAN or a keyboard.
- **User** runs every `sudo tailscale` command and does the admin console steps. Never ask them to
  paste an auth key in the chat; `sudo tailscale up` without one prints a sign-in link.
- If an exit node is in use, don't have them run `tailscale up` with other flags; use
  `tailscale set`, which changes only the setting it is given.
- Don't add an SSH key, share the server or widen the tailnet policy unless the user asked for it
  and named the person.
- Verify with `tailscale status` and
  `tailscale debug prefs | grep -E 'RunSSH|ExitNodeAllowLANAccess'`. The user tests from another
  network.

### 8. Final check

Have the user add a torrent they have the right to download, such as a Linux ISO, or a Creative
Commons film to see it in Jellyfin. Without printing credentials, check its category, path and
in-order setting:

```bash
docker compose exec qbittorrent sh -c 'curl -s "localhost:$WEBUI_PORT/api/v2/torrents/info" |
  jq -c ".[] | {name, category, save_path, state, seq_dl}"'
```

Finish with a short summary: the two links, who has remote access, what was skipped, and the update
command.

## Working on the code

- `setup.sh` must stay safe to run again and never overwrite existing settings. Its qBittorrent
  settings apply only to new installs; existing ones are changed in the WebUI.
- A new setting goes in `.env.example` and in the README's settings table.
- `compose.yaml` must work without a GPU; GPU parts stay in `compose.gpu.yaml`.
- `on-added.sh` runs inside the container, where the API needs no login from localhost. The
  sequential and first/last-piece endpoints are toggles, so check the state before calling them.
- `killswitch.sh` runs as root: validate anything it reads from `.env`.
- Check changes with `bash -n` on each script,
  `docker compose config -q` and `bash killswitch.sh rules`. Test installs from a fresh clone, on
  other ports, and not in a small `/tmp`.
