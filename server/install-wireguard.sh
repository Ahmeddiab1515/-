#!/usr/bin/env bash
set -euo pipefail

# Initial WireGuard server setup for Ubuntu 22.04/24.04.
# Run on a server you own or are authorized to administer.
if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run with sudo: sudo bash install-wireguard.sh"
  exit 1
fi

read -r -p "Public IPv4 address or DNS name of this server: " ENDPOINT
if [[ -z "$ENDPOINT" ]]; then echo "Endpoint is required."; exit 1; fi
read -r -p "WireGuard UDP port [51820]: " WG_PORT
WG_PORT=${WG_PORT:-51820}
read -r -p "Client name [iphone]: " CLIENT_NAME
CLIENT_NAME=${CLIENT_NAME:-iphone}
CLIENT_NAME=$(printf '%s' "$CLIENT_NAME" | tr -cd '[:alnum:]_-')
[[ -n "$CLIENT_NAME" ]] || { echo "Invalid client name."; exit 1; }

apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y wireguard iptables

umask 077
install -d -m 700 /etc/wireguard
SERVER_PRIV=$(wg genkey)
SERVER_PUB=$(printf '%s' "$SERVER_PRIV" | wg pubkey)
CLIENT_PRIV=$(wg genkey)
CLIENT_PUB=$(printf '%s' "$CLIENT_PRIV" | wg pubkey)
CLIENT_PSK=$(wg genpsk)
WAN_IF=$(ip -o -4 route show to default | awk '{print $5}' | head -n1)
[[ -n "$WAN_IF" ]] || { echo "Could not detect the default network interface."; exit 1; }

cat >/etc/sysctl.d/99-wireguard-forward.conf <<'SYSCTL'
net.ipv4.ip_forward=1
SYSCTL
sysctl --system >/dev/null

cat >/etc/wireguard/wg0.conf <<EOF
[Interface]
Address = 10.66.66.1/24
ListenPort = $WG_PORT
PrivateKey = $SERVER_PRIV
PostUp = iptables -A FORWARD -i wg0 -j ACCEPT; iptables -A FORWARD -o wg0 -j ACCEPT; iptables -t nat -A POSTROUTING -o $WAN_IF -j MASQUERADE
PostDown = iptables -D FORWARD -i wg0 -j ACCEPT; iptables -D FORWARD -o wg0 -j ACCEPT; iptables -t nat -D POSTROUTING -o $WAN_IF -j MASQUERADE

[Peer]
PublicKey = $CLIENT_PUB
PresharedKey = $CLIENT_PSK
AllowedIPs = 10.66.66.2/32
EOF
chmod 600 /etc/wireguard/wg0.conf

install -d -m 700 "/root/wireguard-clients"
cat >"/root/wireguard-clients/$CLIENT_NAME.conf" <<EOF
[Interface]
PrivateKey = $CLIENT_PRIV
Address = 10.66.66.2/32
DNS = 1.1.1.1

[Peer]
PublicKey = $SERVER_PUB
PresharedKey = $CLIENT_PSK
Endpoint = $ENDPOINT:$WG_PORT
AllowedIPs = 0.0.0.0/0
PersistentKeepalive = 25
EOF
chmod 600 "/root/wireguard-clients/$CLIENT_NAME.conf"

if command -v ufw >/dev/null 2>&1; then
  ufw allow "$WG_PORT/udp" || true
fi
systemctl enable --now wg-quick@wg0

echo
echo "WireGuard server started."
echo "Client profile saved privately to /root/wireguard-clients/$CLIENT_NAME.conf"
echo "Import that file into the official WireGuard app. Never upload or share it publicly."
echo "If your VPS provider has a network firewall, allow UDP port $WG_PORT there too."
