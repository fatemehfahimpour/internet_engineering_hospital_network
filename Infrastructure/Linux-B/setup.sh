#!/bin/sh

set -eu

# ============================================================
# Linux B - Hospital B
# Child Authoritative DNS Server
# ============================================================

LAN_IF="${1:-eth0}"
WAN_IF="${2:-eth1}"

LAN_IP="10.40.0.132"
LAN_CIDR="10.40.0.132/28"
GATEWAY="10.40.0.129"
PARENT_DNS="10.40.0.194"
INTERNAL_NETWORK="10.40.0.0/24"

ZONE="hospital-b.emergency.test"
ZONE_FILE="/etc/bind/db.hospital-b.emergency.test"
CONF="/etc/bind/named.conf"

CACHING_DNS="10.40.0.4"


echo "================================================"
echo "Linux B - Hospital B Configuration"
echo "================================================"

# ============================================================
# STEP 1: Configure OpenRC Networking
# ============================================================

echo "[1] Configuring networking..."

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

echo "OK: Network interfaces enabled."

# ============================================================
# STEP 2: Configure Internal Network
# ============================================================

echo "[2] Configuring internal network..."

ip addr replace "$LAN_CIDR" dev "$LAN_IF"

ip route replace "$INTERNAL_NETWORK" via "$GATEWAY" dev "$LAN_IF"

echo "OK: Internal network configured."

# ============================================================
# STEP 3: Configure NAT and DHCP
# ============================================================

echo "[3] Configuring NAT and DHCP..."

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
ip route show

# ============================================================
# STEP 4: Configure Alpine Repository
# ============================================================

echo "[4] Configuring Alpine repositories..."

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

# ============================================================
# STEP 5: Install BIND9 and DNS Tools AND PYTHON
# ============================================================

echo "[5] Installing BIND9 and DNS tools..."

if ! command -v named >/dev/null 2>&1 || \
   ! command -v dig >/dev/null 2>&1 || \
   ! command -v named-checkconf >/dev/null 2>&1; then

    apk update
    apk add bind bind-tools
fi

echo "BIND Version:"
named -v

echo "DIG Version:"
dig -v

echo "Installing Python 3..."

if ! command -v python3 >/dev/null 2>&1; then
    apk add python3
fi

echo "Python version:"
python3 --version


# ============================================================
# STEP 6: Prepare BIND Directories
# ============================================================

echo "[6] Preparing BIND directories..."

mkdir -p /etc/bind
mkdir -p /var/bind

# ============================================================
# STEP 7: Configure Child Authoritative DNS
# ============================================================
echo "[7] Configuring Child Authoritative DNS..."

TMP_CONF=$(mktemp /etc/bind/named.conf.XXXXXX)
TMP_ZONE=$(mktemp /etc/bind/db.hospital-b.emergency.test.XXXXXX)

trap 'rm -f "$TMP_CONF" "$TMP_ZONE"' EXIT

cat > "$TMP_CONF" <<EOF
options {
    directory "/var/bind";

    listen-on port 53 {
        127.0.0.1;
        ${LAN_IP};
    };

    listen-on-v6 { none; };

    allow-query {
        127.0.0.1;
        ${INTERNAL_NETWORK};
    };

    recursion no;

    dnssec-validation no;
};

zone "${ZONE}" {
    type primary;
    file "${ZONE_FILE}";
};
EOF

# ============================================================
# STEP 8: Create Child DNS Zone
# ============================================================

echo "[8] Creating DNS zone..."

SERIAL="$(date +%Y%m%d)01"

cat > "$TMP_ZONE" <<EOF
\$ORIGIN ${ZONE}.
\$TTL 90
@       IN      SOA     ns1.${ZONE}. hostmaster.${ZONE}. (
                        ${SERIAL}    ; Serial
                        3600         ; Refresh
                        600          ; Retry
                        604800       ; Expire
                        30           ; Negative Cache TTL
)

; ------------------------------------------------------------
; Authoritative Name Server
; ------------------------------------------------------------

@               IN      NS      ns1.${ZONE}.

; ------------------------------------------------------------
; Name Server Address
; ------------------------------------------------------------

ns1             IN      A       ${LAN_IP}

; ------------------------------------------------------------
; Hospital B Node Address
; ------------------------------------------------------------

node            IN      A       ${LAN_IP}

; ------------------------------------------------------------
; Backup Server Address
; ------------------------------------------------------------

backup          IN      A       ${LAN_IP}

EOF

# ============================================================
# STEP 9: Validate Configuration and Zone
# ============================================================
echo "[9] Validating BIND configuration..."

named-checkconf "$TMP_CONF"

echo "Configuration syntax is valid."

named-checkzone "$ZONE" "$TMP_ZONE"

echo "DNS zone is valid."

# ============================================================
# STEP 10: Install Configuration Files
# ============================================================

echo "[10] Installing configuration files..."

if [ -f "$CONF" ] && [ ! -e "$CONF.bak" ]; then
    cp -p "$CONF" "$CONF.bak"
fi

if [ -f "$ZONE_FILE" ] && [ ! -e "$ZONE_FILE.bak" ]; then
    cp -p "$ZONE_FILE" "$ZONE_FILE.bak"
fi

chmod 644 "$TMP_CONF"
chmod 644 "$TMP_ZONE"

mv -f "$TMP_CONF" "$CONF"
mv -f "$TMP_ZONE" "$ZONE_FILE"

named-checkconf -z "$CONF"

echo "OK: Configuration files installed."

# ============================================================
# STEP 11: Enable and Start BIND9
# ============================================================

echo "[11] Enabling BIND9..."

rc-update add named default

if rc-service named status >/dev/null 2>&1; then
    rc-service named restart
else
    rc-service named start
fi

rc-service named status

echo "OK: BIND9 is running."

# ============================================================
# COMPLETED
# ============================================================

echo "================================================"
echo "Linux B Configuration Completed Successfully!"
echo "================================================"

echo "IP Address: ${LAN_IP}"
echo "DNS Zone: ${ZONE}"
echo "DNS Server: ${LAN_IP}"
echo "Backup Host: backup.${ZONE}"
echo "================================================"

# ============================================================
# Configure Local DNS Resolver
# ============================================================

echo "Configuring local DNS resolver..."

if [ -f /etc/resolv.conf ] && [ ! -e /etc/resolv.conf.bak ]; then
    cp -p /etc/resolv.conf /etc/resolv.conf.bak
fi

printf 'nameserver %s\n' "$CACHING_DNS" > /etc/resolv.conf

echo "Local DNS resolver configured successfully."
echo "Caching DNS Server: ${CACHING_DNS}"
