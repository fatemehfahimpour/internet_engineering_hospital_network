#!/bin/sh
set -eu

CACHING_DNS="10.40.0.4"

# ==========================================
# Linux C - Command Center
# Parent DNS Server
# ==========================================

# ============================================================
# Configure and start OpenRC networking
# ============================================================

echo "Configuring networking..."

mkdir -p /etc/network

cat > /etc/network/interfaces <<'EOF'
auto lo
iface lo inet loopback
EOF

rc-service networking start

echo "Networking started successfully."

# ==========================================
# STEP 1: Internal Network Configuration
# ==========================================
#تنظیمات ip مورد نیاز برای c ...................................................
echo "[1/5] Configuring internal network..."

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
# اماده سازی برای دانلود ....................................................................
echo "[3/5] Configuring Alpine repository..."

release=$(cut -d. -f1,2 /etc/alpine-release)

repo="https://dl-cdn.alpinelinux.org/alpine/v${release}/main"

if ! grep -Fxq "$repo" /etc/apk/repositories; then

    printf '%s\n' "$repo" >> /etc/apk/repositories

fi


# ==========================================
# STEP 4: Install BIND9 and DNS Tools AND PYTHON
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

echo "Installing Python 3..."

if ! command -v python3 >/dev/null 2>&1; then
    apk add python3
fi

echo "Python version:"
python3 --version

# ==========================================
# STEP 5: Configure Parent DNS Server
# ==========================================

echo "[5/5] Configuring Parent DNS Server..."

mkdir -p /etc/bind

conf=/etc/bind/named.conf

tmp=$(mktemp /etc/bind/named.conf.XXXXXX)

trap 'rm -f "$tmp"' EXIT
# تنظیمات اصلی bind ..................................................................
cat > "$tmp" << 'EOF'
options {
    directory "/var/bind";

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


# ============================================================
# Parent DNS Zone - emergency.test
# ============================================================

printf '\n[6/6] Creating parent DNS zone\n'

zone_name="emergency.test"
zone_file="/etc/bind/db.emergency.test"

tmp_zone=$(mktemp /etc/bind/db.emergency.test.XXXXXX)

trap 'rm -f "$tmp" "$tmp_zone"' EXIT
# آماده سازی دیتابیس زون..................................................................
cat > "$tmp_zone" <<'EOF'
$ORIGIN emergency.test.
$TTL 90

@       IN      SOA     ns1.emergency.test. admin.emergency.test. (
                        2026122801  ; Serial
                        3600        ; Refresh
                        600         ; Retry
                        604800      ; Expire
                        30          ; Negative Cache TTL
)

; ------------------------------------------------------------
; Authoritative Name Server
; ------------------------------------------------------------

@               IN      NS      ns1.emergency.test.

; ------------------------------------------------------------
; Address Records
; ------------------------------------------------------------

ns1             IN      A       10.40.0.194
center          IN      A       10.40.0.194
hospital-a      IN      A       10.40.0.4

; ------------------------------------------------------------
; Service Aliases
; ------------------------------------------------------------

dispatch    30  IN      CNAME   center.emergency.test.
reports     30  IN      CNAME   dispatch.emergency.test.

; ------------------------------------------------------------
; Delegation - Hospital B
; ------------------------------------------------------------

hospital-b      IN      NS      ns1.hospital-b.emergency.test.

; ------------------------------------------------------------
; Glue Record
; ------------------------------------------------------------

ns1.hospital-b  IN      A       10.40.0.132

EOF

# Validate the temporary zone file
echo "Validating zone: $zone_name"

named-checkzone "$zone_name" "$tmp_zone"

# Set file permissions
chmod 644 "$tmp_zone"

# Backup the existing zone file
if [ -f "$zone_file" ] && [ ! -e "$zone_file.bak" ]; then
    cp -p "$zone_file" "$zone_file.bak"
fi

# Install the validated zone file
mv -f "$tmp_zone" "$zone_file"

# Validate BIND configuration and load primary zones
named-checkconf -z "$conf"

echo "OK: Parent DNS zone created and validated."
echo "Zone: $zone_name"
echo "File: $zone_file"
echo "BIND has not been started yet."


# ============================================================
# Start BIND9
# ============================================================

printf '\n[7/8] Starting BIND9\n'

named-checkconf -z /etc/bind/named.conf

if rc-service named status >/dev/null 2>&1; then
    rc-service named restart
else
    rc-service named start
fi

rc-service named status

echo "OK: BIND9 is running."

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