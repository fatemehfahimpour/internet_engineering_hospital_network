#!/bin/sh
set -eu

# ==========================================
# Linux C - Command Center
# Parent DNS Server
# ==========================================


# ==========================================
# STEP 1: Internal Network Configuration
# ==========================================

echo "[1/5] Configuring internal network..."

ip link set lo up
ip link set eth0 up

ip addr replace 10.40.0.194/29 dev eth0

ip route replace 10.40.0.0/24 via 10.40.0.193 dev eth0


# ==========================================
# STEP 2: NAT and Internet Configuration
# ==========================================

echo "[2/5] Configuring NAT and routing..."

ip link set eth1 up

has_nat_route() {
    ip route show default | grep -Eq ' dev eth1( |$)'
}

# Request DHCP only when needed
if ! ip -4 addr show dev eth1 | grep -q 'inet ' || ! has_nat_route; then

    udhcpc -i eth1 -n -t 5 -T 3 -p /run/udhcpc-eth1.pid

fi

# Check NAT default route
if ! has_nat_route; then

    echo "ERROR: No default route via eth1."
    exit 1

fi

# Remove old internal default route if present
if ip route show default | grep -q '^default via 10\.40\.0\.193 dev eth0'; then

    ip route del default via 10.40.0.193 dev eth0 # برای وصل شدن به اینترنت با استفاده از nat

fi

echo "Current routing table:"
ip route show


# ==========================================
# STEP 3: Configure Alpine Repository
# ==========================================

echo "[3/5] Configuring Alpine repository..."

release=$(cut -d. -f1,2 /etc/alpine-release)

repo="https://dl-cdn.alpinelinux.org/alpine/v${release}/main"

if ! grep -Fxq "$repo" /etc/apk/repositories; then

    printf '%s\n' "$repo" >> /etc/apk/repositories

fi


# ==========================================
# STEP 4: Install BIND9 and DNS Tools
# ==========================================

echo "[4/5] Installing BIND9 and DNS tools..."

if ! command -v named >/dev/null || \
   ! command -v dig >/dev/null || \
   ! command -v named-checkconf >/dev/null; then

    apk update
    apk add bind bind-tools

fi

echo "BIND9 Version:"
named -v

echo "DIG Version:"
dig -v


# ==========================================
# STEP 5: Configure Parent DNS Server
# ==========================================

echo "[5/5] Configuring Parent DNS Server..."

mkdir -p /etc/bind

conf=/etc/bind/named.conf

tmp=$(mktemp /etc/bind/named.conf.XXXXXX)

trap 'rm -f "$tmp"' EXIT

cat > "$tmp" << 'EOF'
options {
    directory "/etc/bind";

    listen-on port 53 {
        127.0.0.1;
        10.40.0.194;
    };

    listen-on-v6 { none; };

    allow-query {
        127.0.0.1;
        10.40.0.0/24;
    };

    recursion no;

    dnssec-validation no;
};

zone "emergency.test" {
    type primary;
    file "/etc/bind/db.emergency.test";
};
EOF


# ==========================================
# Validate DNS configuration
# ==========================================

echo "Checking DNS configuration..."

named-checkconf "$tmp"

chmod 644 "$tmp"

# Backup previous configuration
if [ -f "$conf" ] && [ ! -e "$conf.bak" ]; then

    cp -p "$conf" "$conf.bak"

fi

mv -f "$tmp" "$conf"

named-checkconf "$conf"


# ==========================================
# Setup Completed
# ==========================================

echo "========================================"
echo "Linux C Configuration Completed!"
echo "Parent DNS configuration is valid."
echo "BIND9 has not been started yet."
echo "========================================"
