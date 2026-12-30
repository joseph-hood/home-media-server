#!/bin/sh
# qBittorrent "run on torrent added": on-added.sh <torrent id>
# - no category chosen -> movies
# - download pieces in order, first/last pieces first, so a file can be played early
# Talks to the WebUI API from inside the container, where localhost needs no login.
set -eu
api="http://localhost:${WEBUI_PORT:-8080}/api/v2/torrents"
id="$1"

info=$(curl -fsS "$api/info?hashes=$id")
get() { printf '%s' "$info" | jq -r ".[0] | .$1"; }

[ -n "$(get category)" ] || curl -fsS "$api/setCategory" -d "hashes=$id" -d category=movies
# These endpoints are toggles, so only call them when the option is off.
[ "$(get seq_dl)" = true ] || curl -fsS "$api/toggleSequentialDownload" -d "hashes=$id"
[ "$(get f_l_piece_prio)" = true ] || curl -fsS "$api/toggleFirstLastPiecePrio" -d "hashes=$id"

# Optional: make a movie/TV download show up in Jellyfin while it is still running.
# Jellyfin's own folder monitor waits for 60s without writes, i.e. until it finishes.
# Needs JELLYFIN_API_KEY (from .env); without one, stop here.
[ -n "${JELLYFIN_API_KEY:-}" ] || exit 0
case "$(get category)" in movies|tv|"") ;; *) exit 0 ;; esac

# Wait (up to 24h) for 5% or 200MB, whichever is first, then ask for a library scan.
tries=0
while [ "$tries" -lt 5760 ]; do
  info=$(curl -fsS "$api/info?hashes=$id") || info='[]'
  [ "$info" != '[]' ] || exit 0          # torrent was removed
  if [ "$(get 'progress as $p | ($p >= 0.05 or .completed >= 200000000)')" = true ]; then
    curl -fsS -X POST "${JELLYFIN_URL:-http://jellyfin:8096}/Library/Refresh" \
      -H "Authorization: MediaBrowser Token=\"$JELLYFIN_API_KEY\""
    exit 0
  fi
  tries=$((tries + 1)); sleep 15
done
