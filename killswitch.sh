#!/usr/bin/env bash
# VPN kill switch for the Docker containers (qBittorrent above all).
#
#   sudo bash killswitch.sh            install (or update) and enable at boot
#   sudo bash killswitch.sh test       turn the exit node off briefly and prove nothing leaks
#   sudo bash killswitch.sh status     show the rules and how many packets they blocked
#   sudo bash killswitch.sh remove     uninstall
#
# Internet traffic from any Docker bridge network may only leave through the VPN
# interface (tailscale0 by default).
# LAN and container-to-container traffic is untouched. The host itself, and containers
# with host networking, are not covered.
#
# Works with any VPN that has its own interface: set VPN_INTERFACE in .env.
# "test" supports Tailscale exit nodes only.
set -euo pipefail

RULES=/etc/docker-killswitch.nft
UNIT=/etc/systemd/system/docker-killswitch.service
TABLE="inet docker_killswitch"
cd "$(dirname "${BASH_SOURCE[0]}")"

VPN_INTERFACE=$(sed -n 's/^VPN_INTERFACE=//p' .env 2>/dev/null | tail -n 1)
VPN_INTERFACE=${VPN_INTERFACE:-tailscale0}
# This ends up in root's firewall rules, so accept nothing but an interface name.
[[ $VPN_INTERFACE =~ ^[A-Za-z0-9_.-]{1,15}$ ]] || { echo "Bad VPN_INTERFACE in .env" >&2; exit 1; }

rules() {
  # Declare + delete + create in one file: nft applies it atomically, with no gap.
  cat <<NFT
table inet docker_killswitch
delete table inet docker_killswitch
table inet docker_killswitch {
  chain forward {
    type filter hook forward priority -10; policy accept;
    iifname "docker0" jump vpn_only
    iifname "br-*" jump vpn_only
  }
  chain vpn_only {
    oifname "$VPN_INTERFACE" return
    ip daddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 } return
    ip6 daddr { fc00::/7, fe80::/10 } return
    counter drop
  }
}
NFT
}

need_root() { [ "$(id -u)" = 0 ] || { echo "Run with sudo." >&2; exit 1; }; }

install_ks() {
  local NFT
  NFT=$(command -v nft) || { echo "nft not found: install the nftables package." >&2; exit 1; }
  rules > "$RULES.new"
  nft -c -f "$RULES.new"            # syntax check before touching anything
  mv "$RULES.new" "$RULES"
  cat > "$UNIT" <<UNITEOF
[Unit]
Description=Block Docker internet traffic outside the VPN
Before=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$NFT -f $RULES
ExecReload=$NFT -f $RULES
ExecStop=$NFT delete table $TABLE

[Install]
WantedBy=multi-user.target
UNITEOF
  systemctl daemon-reload
  systemctl enable docker-killswitch.service
  systemctl reload-or-restart docker-killswitch.service
  nft list table $TABLE >/dev/null
  echo "Kill switch is on, and will be at every boot."
}

# Exit IP as seen by a throwaway container on qBittorrent's network ("blocked" if none).
container_ip() {
  docker run --rm --network "$NETWORK" --entrypoint curl \
    lscr.io/linuxserver/qbittorrent:latest -s -m 8 https://1.1.1.1/cdn-cgi/trace 2>/dev/null \
    | sed -n 's/^ip=//p' | grep . || echo blocked
}

restore() {
  tailscale set --exit-node="$EXIT_NODE" --exit-node-allow-lan-access="$LAN_ACCESS" \
    || echo "WARNING: could not restore the exit node" >&2
  if [ "$PAUSED" = 1 ]; then docker unpause "$QBT" >/dev/null; fi
}

test_ks() {
  nft list table $TABLE >/dev/null 2>&1 || { echo "Not installed yet." >&2; exit 1; }
  local before during after ok=1 prefs
  PAUSED=0
  [ "$VPN_INTERFACE" = tailscale0 ] || { echo "The test only supports Tailscale." >&2; exit 1; }
  command -v jq >/dev/null || { echo "The test needs jq." >&2; exit 1; }
  QBT=$(docker compose ps -q qbittorrent)
  [ -n "$QBT" ] || { echo "Start the stack first: docker compose up -d" >&2; exit 1; }
  NETWORK=$(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}{{end}}' "$QBT")
  # Remember the current exit node, to put the same one back.
  prefs=$(tailscale debug prefs)
  EXIT_NODE=$(jq -r 'if (.AutoExitNode // "") != "" then "auto:" + .AutoExitNode else "" end' <<<"$prefs")
  [ -n "$EXIT_NODE" ] || EXIT_NODE=$(tailscale status --json | jq -r '.ExitNodeStatus.TailscaleIPs[0] // "" | sub("/.*"; "")')
  [ -n "$EXIT_NODE" ] || { echo "No Tailscale exit node is in use." >&2; exit 1; }
  LAN_ACCESS=$(jq -r '.ExitNodeAllowLANAccess // false' <<<"$prefs")
  before=$(container_ip); echo "exit node on:   $before"
  trap restore EXIT                 # always put the exit node back
  if [ "$(docker inspect -f '{{.State.Status}}' "$QBT")" = running ]; then
    docker pause "$QBT" >/dev/null; PAUSED=1
  fi
  tailscale set --exit-node=
  sleep 3
  during=$(container_ip); echo "exit node off:  $during"
  trap - EXIT; restore
  sleep 5
  after=$(container_ip); echo "exit node back: $after"
  [ "$before" != blocked ] || ok=0
  [ "$during" = blocked ] || ok=0
  [ "$after" != blocked ] || ok=0
  if [ "$ok" = 1 ]; then echo "PASS"; else echo "FAIL"; exit 1; fi
}

remove_ks() {
  systemctl disable --now docker-killswitch.service 2>/dev/null || true
  nft delete table $TABLE 2>/dev/null || true
  rm -f "$UNIT" "$RULES"
  systemctl daemon-reload
  echo "Kill switch removed."
}

case "${1:-install}" in
  install) need_root; install_ks ;;
  test)    need_root; test_ks ;;
  status)  need_root; systemctl is-active docker-killswitch.service || true; nft list table $TABLE ;;
  remove)  need_root; remove_ks ;;
  rules)   rules ;;                 # print only
  *) echo "Usage: sudo bash killswitch.sh [install|test|status|remove|rules]" >&2; exit 2 ;;
esac
