#!/usr/bin/env bash
# First-time setup. Run as the user who will own the media, not as root:
#   ./setup.sh
# Creates .env, the folders and qBittorrent's initial settings. Safe to run again:
# it never overwrites an existing .env or qBittorrent config.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
IMAGE=lscr.io/linuxserver/qbittorrent:latest

[ "$(id -u)" != 0 ] || { echo "Run this as your normal user, not root." >&2; exit 1; }
docker compose version >/dev/null 2>&1 && docker info >/dev/null 2>&1 || {
  echo "Docker with the compose plugin is needed, and your user must be able to use it:" >&2
  echo "https://docs.docker.com/engine/install/" >&2; exit 1; }

set_env() { sed -i "s|^$1=.*|$1=$2|" .env; }
get_env() { sed -n "s/^$1=//p" .env | tail -n 1; }

if [ ! -e .env ]; then
  (umask 077; cp .env.example .env); chmod 600 .env
  tz=$(timedatectl show -p Timezone --value 2>/dev/null || cat /etc/timezone 2>/dev/null || true)
  set_env TZ "${tz:-Etc/UTC}"
  set_env PUID "$(id -u)"
  set_env PGID "$(id -g)"
  # The LAN address is the one on the default route's interface (a VPN keeps its own table).
  dev=$(ip -4 route show default | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -n 1)
  ip=$(ip -4 -o addr show dev "${dev:-lo}" scope global | awk '{sub("/.*","",$4); print $4; exit}')
  [ -z "$ip" ] || set_env SERVER_IP "$ip"
  if [ -e /dev/dri/renderD128 ]; then
    set_env RENDER_GID "$(stat -c %g /dev/dri/renderD128)"
    video=$(getent group video | cut -d: -f3 || true)
    [ -z "$video" ] || set_env VIDEO_GID "$video"
  else
    set_env COMPOSE_FILE compose.yaml
  fi
  echo "Created .env. Review it now if you want another MEDIA_DIR or other ports."
  if [ -t 0 ]; then read -rp "Press Enter to continue, or Ctrl+C to edit .env and run this again. "; fi
fi

media=$(get_env MEDIA_DIR)
if ! mkdir -p "$media"/{movies,tv,music,audiobooks} 2>/dev/null || [ ! -w "$media/movies" ]; then
  echo "Cannot write to $media. Create it, then run this again:" >&2
  echo "  sudo install -d -o $(id -un) -g $(id -gn) \"$media\"" >&2
  exit 1
fi
mkdir -p jellyfin/config jellyfin/cache qbittorrent/config/qBittorrent

conf=qbittorrent/config/qBittorrent/qBittorrent.conf
if [ ! -e "$conf" ]; then
  docker image inspect "$IMAGE" >/dev/null 2>&1 || docker pull "$IMAGE"
  # The image has python3, so the host does not need it. Prints: password, then its hash.
  creds=$(docker run --rm --network none --entrypoint python3 "$IMAGE" -c '
import base64, hashlib, os, secrets
pw, salt = secrets.token_urlsafe(12), os.urandom(16)
key = hashlib.pbkdf2_hmac("sha512", pw.encode(), salt, 100000, 64)
print(pw); print(base64.b64encode(salt).decode() + ":" + base64.b64encode(key).decode())')
  password=$(sed -n 1p <<<"$creds"); hash=$(sed -n 2p <<<"$creds")
  [ -n "$password" ] && [ -n "$hash" ] || { echo "Could not create a password." >&2; exit 1; }
  cat > qbittorrent/config/qBittorrent/categories.json <<'JSON'
{
    "audiobooks": { "save_path": "/media/audiobooks" },
    "movies": { "save_path": "/media/movies" },
    "music": { "save_path": "/media/music" },
    "tv": { "save_path": "/media/tv" }
}
JSON
  (umask 077; cat > "$conf" <<CONF
[AutoRun]
OnTorrentAdded\\Enabled=true
OnTorrentAdded\\Program=/scripts/on-added.sh \\"%K\\"
enabled=false
program=

[BitTorrent]
Session\\AddExtensionToIncompleteFiles=false
Session\\DefaultSavePath=/media/movies
Session\\DisableAutoTMMByDefault=false
Session\\GlobalUPSpeedLimit=1024
Session\\IgnoreSlowTorrentsForQueueing=true
Session\\MaxActiveDownloads=3
Session\\MaxActiveTorrents=5
Session\\MaxActiveUploads=3
Session\\Port=$(get_env TORRENT_PORT)
Session\\QueueingSystemEnabled=true
Session\\TempPathEnabled=false

[LegalNotice]
Accepted=true

[Preferences]
Connection\\UPnP=false
WebUI\\Address=*
WebUI\\LocalHostAuth=false
WebUI\\Password_PBKDF2="@ByteArray($hash)"
WebUI\\Port=$(get_env QBT_WEBUI_PORT)
WebUI\\ServerDomains=*
WebUI\\Username=admin
CONF
  )
  echo
  echo "qBittorrent login: admin / $password"
  echo "Shown only once. Change it in the WebUI under Options > WebUI."
fi

echo
echo "Ready. If you use a VPN, set it up first (see README). Then start with:"
echo "  docker compose up -d"
echo "Jellyfin:    http://$(get_env SERVER_IP):$(get_env JELLYFIN_PORT)"
echo "qBittorrent: http://$(get_env SERVER_IP):$(get_env QBT_WEBUI_PORT)"
