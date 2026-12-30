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

### First run of Jellyfin

1. Open Jellyfin, create your account and add the libraries. The folders are `/media/movies`,
   `/media/tv`, `/media/music` and `/media/audiobooks`. Leave real-time monitoring on.
2. With a GPU: **Dashboard > Playback > Transcoding**, choose VA-API and device
   `/dev/dri/renderD128`, and enable only the codecs your GPU supports. To list them:
   `docker compose exec jellyfin /usr/lib/jellyfin-ffmpeg/vainfo`
3. To see movies and TV before they finish: create a key in **Dashboard > API Keys**, set
   `JELLYFIN_API_KEY` in `.env`, and run `docker compose up -d`.

## Good to know

- **Watching early:** pieces are fetched in order, and Jellyfin is asked to scan at 5% or 200 MB.
  Playback breaks if it catches up with the download.
- **TV:** season packs are matched more reliably than single episodes, which land loose in `tv/`.
- **Limits:** the upload cap (1 MiB/s) and queue sizes are in the WebUI under
  **Options > Speed** and **BitTorrent**.
- **Changing ports:** edit `.env`, then run `docker compose up -d`.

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

## Security

- Don't forward the qBittorrent WebUI port on your router. For remote access use a VPN such as
  Tailscale.
- Docker's published ports bypass `ufw` rules.
- `.env` and `qbittorrent/config/` hold credentials. Both are ignored by git.

## Everyday commands

```bash
docker compose ps
docker compose logs -f jellyfin
docker compose pull && docker compose up -d    # update
docker image prune -f                          # remove old images
```

You are responsible for having the right to download and share what you add.
