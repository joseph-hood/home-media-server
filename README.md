# home-media-server

[Jellyfin](https://jellyfin.org) and [qBittorrent](https://www.qbittorrent.org) in Docker on a
headless Linux server, set up to work together:

- Add a torrent in the WebUI from any machine, pick a category, and it lands in the matching
  library folder: `movies` (the default), `tv`, `music` or `audiobooks`.
- Finished downloads appear in Jellyfin about a minute later, without a manual scan.
- Optionally, movies and TV appear while they are still downloading, so you can start early.
- Seeding is capped and runs at low CPU priority, to stay out of the way of playback.
- Optional kill switch: containers can only reach the internet through your VPN.

Everything specific to your machine lives in `.env`, which is not tracked by git.
Developed on Ubuntu Server 26.04 (x86-64); other systemd distributions should work.

**Contents:** [Requirements](#requirements) · [Install](#install) ·
[Guided install with Claude Code](#guided-install-with-claude-code) · [Daily use](#daily-use) ·
[Settings](#settings) · [VPN and kill switch](#vpn-and-kill-switch) ·
[Remote support](#remote-support) · [Security](#security) ·
[Maintenance](#maintenance) · [Troubleshooting](#troubleshooting) · [How it works](#how-it-works)

## Requirements

- [Docker Engine](https://docs.docker.com/engine/install/) with the compose plugin, usable by
  your user (`docker info` works without sudo)
- About 4 GB of RAM, and at least 2 GB of free disk space (Jellyfin will not start with less)
- Optional: an Intel or AMD GPU for hardware transcoding

## Install

```bash
git clone https://github.com/joseph-hood/home-media-server.git
cd home-media-server
./setup.sh
```

`setup.sh` creates `.env` with the values it detects, the media folders, and qBittorrent's
initial settings, then prints the WebUI password **once**. It never overwrites existing settings.
Media goes in `/srv/media` unless you change `MEDIA_DIR` in `.env`.

If you use a VPN, [set it up now](#vpn-and-kill-switch), before adding torrents. Then:

```bash
docker compose up -d
```

| Service     | Default address      |
|-------------|----------------------|
| Jellyfin    | `http://SERVER:8096` |
| qBittorrent | `http://SERVER:8080` |

`SERVER` is the server's LAN address; `setup.sh` prints both links. The qBittorrent user is `admin`.

### First run of Jellyfin

1. Open Jellyfin, create your account and add the libraries. The folders are `/media/movies`,
   `/media/tv`, `/media/music` and `/media/audiobooks`. Leave real-time monitoring on.
2. With a GPU: **Dashboard > Playback > Transcoding**, choose VA-API and device
   `/dev/dri/renderD128`, and enable only the codecs your GPU supports. To list them:
   `docker compose exec jellyfin /usr/lib/jellyfin-ffmpeg/vainfo`
3. To see movies and TV before they finish: create a key in **Dashboard > API Keys**, set
   `JELLYFIN_API_KEY` in `.env`, and run `docker compose up -d`.

### Check that it works

1. In qBittorrent, add a torrent and pick a category.
2. Its save path should be `/media/<category>`, and "Download in sequential order" should be on.
3. About a minute after it finishes, it should be in Jellyfin.

## Guided install with Claude Code

The repo includes a [CLAUDE.md](CLAUDE.md) with a step-by-step setup guide. Clone the repo, run
[`claude`](https://claude.com/claude-code) inside it and ask: *"Set this up on this server."*
Claude does the checks and configuration, and tells you when to do the parts that need you:
sudo commands, passwords, and the first-run pages in your browser.

## Daily use

- **Watching early:** pieces are fetched in order, and Jellyfin is asked to scan at 5% or 200 MB.
  Playback breaks if it catches up with the download.
- **TV:** season packs are matched more reliably than single episodes, which land loose in `tv/`.
- **Limits:** the upload cap (1 MiB/s) and queue sizes are in the WebUI under
  **Options > Speed** and **BitTorrent**.

## Settings

All in `.env`. Apply changes with `docker compose up -d`.

| Setting | Meaning |
|---|---|
| `COMPOSE_FILE` | Compose files in use. Remove `:compose.gpu.yaml` if there is no `/dev/dri` |
| `TZ` | Time zone, such as `Europe/Paris` |
| `PUID`, `PGID` | User and group that own the media and app data (see `id`) |
| `MEDIA_DIR` | Library folder. After changing it, run `./setup.sh` again to create the subfolders |
| `SERVER_IP` | LAN address that Jellyfin announces to its clients |
| `RENDER_GID`, `VIDEO_GID` | Groups that own `/dev/dri` |
| `JELLYFIN_PORT`, `QBT_WEBUI_PORT` | Web ports |
| `TORRENT_PORT` | Port for incoming peers. Forwarding it can improve speeds, if your VPN or router allows it |
| `QBT_MEM_LIMIT` | Memory cap for qBittorrent |
| `JELLYFIN_API_KEY` | Optional. Shows movies and TV while they download |
| `VPN_INTERFACE` | VPN interface for the kill switch. Run `sudo bash killswitch.sh` again after changing it |

Categories, speed limits and queue sizes belong to qBittorrent: change them in its WebUI.

**Media on a separate drive:** mount it before starting the stack, and add it to `/etc/fstab`. If it
isn't mounted, downloads go into the empty folder on the system disk instead.

## VPN and kill switch

The VPN runs on the host, and all container traffic follows the host's routing. For example,
with a [Tailscale exit node](https://tailscale.com/kb/1103/exit-nodes):

```bash
sudo tailscale set --exit-node=<node> --exit-node-allow-lan-access=true
```

Without `--exit-node-allow-lan-access=true` you can lose access to the server from your LAN.

For another VPN, set `VPN_INTERFACE` in `.env` (for example `wg0`). Then:

```bash
sudo bash killswitch.sh          # install, and enable at every boot
sudo bash killswitch.sh test     # Tailscale only, needs jq: prove nothing leaks
sudo bash killswitch.sh status   # rules, and how many packets were blocked
sudo bash killswitch.sh remove
```

It applies to **every** Docker bridge network on the machine, not just this project. With the VPN
down, containers have no internet but stay reachable on the LAN. The host itself, including DNS
lookups it makes for containers, is not covered.

Check which address qBittorrent uses:

```bash
docker compose exec qbittorrent curl -s https://1.1.1.1/cdn-cgi/trace | grep '^ip='
```

## Remote support

[Tailscale](https://tailscale.com) puts the server on a private network (a *tailnet*), so it can be
maintained from anywhere without opening ports on the router. It works with or without the exit
node and kill switch above.

**Do this from the server's keyboard or over the LAN,** so a mistake can't lock you out.

### 1. Join the tailnet

Skip this if the server already uses Tailscale.

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up          # prints a link: open it and sign in
tailscale status           # the server should be listed
```

Sign in with the account of whoever will maintain the server. If that's not the owner of the
server, both should agree to it: that account controls the server's remote access.

### 2. Stop the key from expiring

By default, a device has to sign in again after 180 days, and until then it drops off the tailnet.
In the [admin console](https://login.tailscale.com/admin/machines), open the server's menu and
choose **Disable Key Expiry**.

### 3. Choose who gets in

**A. You, from your own devices.** Turn on Tailscale SSH, which needs no SSH keys or passwords:

```bash
sudo tailscale set --ssh
```

Then install Tailscale on your laptop, sign in with the same account, and run `ssh USER@SERVER`,
where `USER` is your user on the server and `SERVER` its name in `tailscale status`. Tailscale's
default policy lets you reach only your own devices this way, and may ask you to confirm in a
browser. If you have changed your policy, it needs an
[SSH rule](https://tailscale.com/kb/1193/tailscale-ssh).

**B. Someone with their own Tailscale account.** Share just this server, not your whole tailnet:

1. In the admin console, open the server's menu, choose **Share**, and send them the invite. Leave
   **Allow use as an exit node** off.
2. Leave Tailscale SSH off (`sudo tailscale set --ssh=false`), so the server's normal SSH answers.
   Sharing with Tailscale SSH on needs extra policy rules.
3. Make sure OpenSSH is installed (`openssh-server` on Debian and Ubuntu). Ask for their **public**
   SSH key, and add it as one line to `~/.ssh/authorized_keys` on the server.
4. They connect with `ssh USER@SERVER_TAILNET_IP`. `tailscale ip -4` on the server shows the address.

Only share with people you trust. Your user can control Docker, which is equivalent to full control
of the server. Unless you restrict it in your policy, they can also reach its other ports.

### 4. Test it

From a phone's mobile data or another network, with Tailscale on:

- `ssh USER@SERVER` logs in.
- `http://SERVER:8096` opens Jellyfin and `http://SERVER:8080` opens qBittorrent (or your ports
  from `.env`). In case B, use the tailnet address instead of the name.

Then reboot the server once and test again, so you know it comes back by itself.

### Ending access

- **A:** `sudo tailscale set --ssh=false`, or remove your device in the admin console.
- **B:** open **Share** for the server in the admin console and revoke the invite, then delete their
  line from `~/.ssh/authorized_keys`.
- **Everything:** `sudo tailscale logout` takes the server off the tailnet. This also ends the exit
  node, so with the kill switch on, containers lose internet access.

Run these from the LAN: they can cut off the connection you are using.

## Security

- Don't forward SSH or the web ports on your router. Use a tailnet for
  [remote support](#remote-support) instead.
- Docker's published ports bypass `ufw` rules.
- `.env` and `qbittorrent/config/` hold credentials. Both are ignored by git.

## Maintenance

```bash
docker compose ps                              # status
docker compose logs -f jellyfin                # follow logs (or qbittorrent)
docker compose pull && docker compose up -d    # update both apps
docker image prune -f                          # remove old images
docker compose down                            # stop; keeps all data
```

**Back up** `.env`, `jellyfin/config/` and `qbittorrent/config/`, with the stack stopped. They
contain credentials, so keep the copy private. Media is not included.

**Uninstall:** `sudo bash killswitch.sh remove`, then `docker compose down`, then delete this
folder. Your media stays in `MEDIA_DIR`.

## Troubleshooting

| Problem | What to do |
|---|---|
| Jellyfin keeps restarting | See `docker compose logs jellyfin`. It needs 2 GB of free disk space |
| Error about `/dev/dri` at startup | No GPU: remove `:compose.gpu.yaml` from `COMPOSE_FILE` in `.env` |
| "port is already allocated" | Change that port in `.env` |
| Finished files don't appear in Jellyfin | Check that the library folder is right and real-time monitoring is on, or run **Scan All Libraries** |
| Unfinished files don't appear | Check `JELLYFIN_API_KEY`, and that the category is `movies` or `tv`. Only torrents added after setting the key are covered |
| Playback stutters | The server is probably converting video its GPU can't handle. Use a client that plays the original format |
| Downloads stalled, kill switch on | The VPN is probably down. `sudo bash killswitch.sh status` shows blocked packets |
| Server gone from the tailnet | Its key may have expired. From the LAN or a keyboard: `sudo tailscale up --force-reauth` |
| Web pages unreachable from the LAN | With Tailscale, set `--exit-node-allow-lan-access=true` |

**Lost the qBittorrent password?** This clears it, and qBittorrent logs a temporary one:

```bash
docker compose stop qbittorrent
sed -i '/Password_PBKDF2/d' qbittorrent/config/qBittorrent/qBittorrent.conf
docker compose start qbittorrent
docker compose logs --since 1m qbittorrent | grep -i password
```

Log in as `admin` and set a new password under **Options > WebUI**.

## How it works

| File | Purpose |
|---|---|
| `compose.yaml` | Both services |
| `compose.gpu.yaml` | Adds the GPU to Jellyfin |
| `.env.example` | Template for `.env` |
| `setup.sh` | First-time setup |
| `killswitch.sh` | Firewall rules that tie containers to the VPN |
| `qbittorrent/scripts/on-added.sh` | Runs for each new torrent |

Both containers see the library at `/media`: qBittorrent can write to it, Jellyfin can only read.
Each category has its own save path, and files download straight into the library. For every new
torrent, `on-added.sh` sets the category to `movies` if you chose none and turns on in-order
downloading. Jellyfin's folder monitor picks a file up once it hasn't changed for 60 seconds. If an
API key is set, `on-added.sh` also asks Jellyfin to scan early.

## License

[MIT](LICENSE). Jellyfin and qBittorrent have their own licenses.

You are responsible for having the right to download and share what you add.
