#!/bin/sh

set -eu

# ============================================================
# Linux A - Hospital A
# Caching DNS Resolver
# ============================================================

LAN_IF="${1:-eth0}"
WAN_IF="${2:-eth1}"

LAN_IP="10.40.0.4"
LAN_CIDR="10.40.0.4/29"
GATEWAY="10.40.0.1"
PARENT_DNS="10.40.0.194"
INTERNAL_NETWORK="10.40.0.0/24"

CONF="/etc/unbound/unbound.conf"

echo "================================================"
echo "Linux A - Hospital A Configuration"
echo "================================================"

# STEP 1 - Networking
mkdir -p /etc/network

if [ ! -s /etc/network/interfaces ]; then
    cat > /etc/network/interfaces <<'EOF'
auto lo
iface lo inet loopback
EOF
fi

rc-service networking start

ip link set lo up
ip link set "$LAN_IF" up
ip link set "$WAN_IF" up

# STEP 2 - Internal Network

ip addr replace "$LAN_CIDR" dev "$LAN_IF"
ip route replace "$INTERNAL_NETWORK" via "$GATEWAY" dev "$LAN_IF"

# STEP 3 - NAT and DHCP

has_nat_route() {
    ip route show default | grep -Eq " dev ${WAN_IF}( |$)"
}

if ! ip -4 addr show dev "$WAN_IF" | grep -q 'inet ' || ! has_nat_route; then
    udhcpc -i "$WAN_IF" -n -t 5 -T 3 -p "/run/udhcpc-${WAN_IF}.pid"
fi

if ! has_nat_route; then
    echo "ERROR: No default route through $WAN_IF."
    exit 1
fi

if ip route show default | grep -q "^default via ${GATEWAY} dev ${LAN_IF}"; then
    ip route del default via "$GATEWAY" dev "$LAN_IF"
fi

echo "Current routing table:"
ip route

# STEP 4 - Alpine Repositories

RELEASE=$(cut -d. -f1,2 /etc/alpine-release)

MAIN_REPO="https://dl-cdn.alpinelinux.org/alpine/v${RELEASE}/main"
COMMUNITY_REPO="https://dl-cdn.alpinelinux.org/alpine/v${RELEASE}/community"

mkdir -p /etc/apk
touch /etc/apk/repositories

if ! grep -Fxq "$MAIN_REPO" /etc/apk/repositories; then
    echo "$MAIN_REPO" >> /etc/apk/repositories
fi

if ! grep -Fxq "$COMMUNITY_REPO" /etc/apk/repositories; then
    echo "$COMMUNITY_REPO" >> /etc/apk/repositories
fi

# STEP 5 - Install Packages

if ! command -v unbound >/dev/null 2>&1 || \
   ! command -v dig >/dev/null 2>&1; then
    apk update
    apk add unbound bind-tools ca-certificates
fi

echo "Installing Python 3..."
if ! command -v python3 >/dev/null 2>&1; then
    apk add python3
fi

echo "Python version:"
python3 --version

# STEP 6 - Unbound Configuration

mkdir -p /etc/unbound

TMP_CONF=$(mktemp /etc/unbound/unbound.conf.XXXXXX)
trap 'rm -f "$TMP_CONF"' EXIT

cat > "$TMP_CONF" <<EOF
server:
    interface: 127.0.0.1
    interface: ${LAN_IP}

    port: 53

    do-ip4: yes
    do-ip6: no

    access-control: 127.0.0.0/8 allow
    access-control: ${INTERNAL_NETWORK} allow

    hide-identity: yes
    hide-version: yes

    qname-minimisation: yes

    # Disable the built-in test. local zone
    local-zone: "test." nodefault

    # Private unsigned DNS zone
    domain-insecure: "emergency.test."

stub-zone:
    name: "emergency.test."
    stub-addr: ${PARENT_DNS}
    stub-first: no
EOF

# STEP 7 - Validate Configuration

unbound-checkconf "$TMP_CONF"

if [ -f "$CONF" ] && [ ! -e "$CONF.bak" ]; then
    cp -p "$CONF" "$CONF.bak"
fi

chmod 644 "$TMP_CONF"
mv -f "$TMP_CONF" "$CONF"

unbound-checkconf "$CONF"

# STEP 8 - Start Unbound
rc-update add unbound default

if rc-service unbound status >/dev/null 2>&1; then
    rc-service unbound restart
else
    rc-service unbound start
fi

rc-service unbound status

# STEP 9 - Configure Local DNS Resolver

cat > /etc/resolv.conf <<'EOF'
nameserver 127.0.0.1
options timeout:2 attempts:2
EOF


