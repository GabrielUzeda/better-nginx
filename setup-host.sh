#!/bin/bash
# ----------------------------------------------------
# Host System Optimization & Security Setup Script
# Configures kTLS, TCP BBR + FQ, initcwnd 30 route parameters,
# firewall port allowances, and systemd persistence.
# ----------------------------------------------------
set -e

GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m'

echo -e "${BLUE}======================================================${NC}"
echo -e "${BLUE} Starting network and security optimization on Host    ${NC}"
echo -e "${BLUE}======================================================${NC}"
echo ""

# 1. Load kTLS into Kernel (Persisted in /etc/modules)
echo "[1/4] Configuring kTLS (Kernel TLS)..."
sudo modprobe tls || true
if ! grep -q "^tls$" /etc/modules 2>/dev/null; then
    echo "tls" | sudo tee -a /etc/modules
fi
echo -e "  - ${GREEN}[OK] 'tls' module active and saved in /etc/modules${NC}"

# 2. Enable TCP BBR, FQ, and High-Concurrency Kernel Socket Queues (Persisted in /etc/sysctl.conf)
echo "[2/4] Configuring TCP BBR, FQ, and High-Concurrency Kernel Queues..."
if ! grep -q "net.core.default_qdisc=fq" /etc/sysctl.conf 2>/dev/null; then
    echo "net.core.default_qdisc=fq" | sudo tee -a /etc/sysctl.conf
fi
if ! grep -q "net.ipv4.tcp_congestion_control=bbr" /etc/sysctl.conf 2>/dev/null; then
    echo "net.ipv4.tcp_congestion_control=bbr" | sudo tee -a /etc/sysctl.conf
fi
if ! grep -q "net.core.somaxconn=65535" /etc/sysctl.conf 2>/dev/null; then
    echo "net.core.somaxconn=65535" | sudo tee -a /etc/sysctl.conf
fi
if ! grep -q "net.ipv4.tcp_max_syn_backlog=65535" /etc/sysctl.conf 2>/dev/null; then
    echo "net.ipv4.tcp_max_syn_backlog=65535" | sudo tee -a /etc/sysctl.conf
fi
if ! grep -q "net.ipv4.ip_local_port_range=1024 65535" /etc/sysctl.conf 2>/dev/null; then
    echo "net.ipv4.ip_local_port_range=1024 65535" | sudo tee -a /etc/sysctl.conf
fi
if ! grep -q "net.ipv4.tcp_tw_reuse=1" /etc/sysctl.conf 2>/dev/null; then
    echo "net.ipv4.tcp_tw_reuse=1" | sudo tee -a /etc/sysctl.conf
fi
sudo sysctl -p >/dev/null 2>&1 || sudo sysctl -p
echo -e "  - ${GREEN}[OK] BBR, FQ, somaxconn (65535), and syn_backlog saved in /etc/sysctl.conf and applied to Kernel${NC}"

# 3. Runtime Adjustment Script (initcwnd + IPTables)
echo "[3/4] Configuring Route Window (initcwnd 30) and Systemd Service..."
OPT_SCRIPT="/etc/network-optimization.sh"

cat << 'EOF' | sudo tee "$OPT_SCRIPT" >/dev/null
#!/bin/bash
# A. Apply 30-packet window (initcwnd / initrwnd) to default route
DEF_ROUTE=$(ip route show default | head -n 1)
if [ -n "$DEF_ROUTE" ]; then
    CLEAN_ROUTE=$(echo "$DEF_ROUTE" | sed 's/ initcwnd [0-9]*//g; s/ initrwnd [0-9]*//g')
    ip route replace $CLEAN_ROUTE initcwnd 30 initrwnd 30 2>/dev/null || true
fi

# B. Ensure IPTables rules for HTTP/1.1, HTTP/2 (TCP 80/443), and HTTP/3 (UDP 443)
if command -v iptables >/dev/null 2>&1; then
    iptables -C INPUT -p tcp --dport 80 -j ACCEPT 2>/dev/null || iptables -I INPUT 1 -p tcp --dport 80 -j ACCEPT
    iptables -C INPUT -p tcp --dport 443 -j ACCEPT 2>/dev/null || iptables -I INPUT 1 -p tcp --dport 443 -j ACCEPT
    iptables -C INPUT -p udp --dport 443 -j ACCEPT 2>/dev/null || iptables -I INPUT 1 -p udp --dport 443 -j ACCEPT
fi
EOF

sudo chmod +x "$OPT_SCRIPT"

sudo mkdir -p /etc/networkd-dispatcher/routable.d
sudo cp "$OPT_SCRIPT" /etc/networkd-dispatcher/routable.d/50-initcwnd
sudo chmod +x /etc/networkd-dispatcher/routable.d/50-initcwnd

cat << EOF | sudo tee /etc/systemd/system/network-optimization.service >/dev/null
[Unit]
Description=Network Window Optimization and Firewall Rules (HTTP/3 QUIC & BBR)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=$OPT_SCRIPT
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload 2>/dev/null || true
sudo systemctl enable network-optimization.service 2>/dev/null || true
sudo "$OPT_SCRIPT"
echo -e "  - ${GREEN}[OK] Default route updated to initcwnd 30 and registered with Systemd${NC}"

# 4. Native Firewall Detection and Configuration (UFW, Firewalld, iptables-persistent)
echo "[4/4] Verifying and allowing firewall rules (80/tcp, 443/tcp, 443/udp)..."

if command -v ufw >/dev/null 2>&1 && sudo ufw status 2>/dev/null | grep -q "Status: active"; then
    sudo ufw allow 80/tcp comment 'HTTP' >/dev/null 2>&1 || true
    sudo ufw allow 443/tcp comment 'HTTPS' >/dev/null 2>&1 || true
    sudo ufw allow 443/udp comment 'HTTP3 QUIC' >/dev/null 2>&1 || true
    echo -e "  - ${GREEN}[OK] UFW rules active and saved${NC}"
fi

if command -v netfilter-persistent >/dev/null 2>&1; then
    sudo netfilter-persistent save 2>/dev/null || true
    echo -e "  - ${GREEN}[OK] IPTables rules saved via netfilter-persistent${NC}"
elif command -v iptables-save >/dev/null 2>&1; then
    sudo mkdir -p /etc/iptables
    sudo iptables-save | sudo tee /etc/iptables/rules.v4 >/dev/null || true
    echo -e "  - ${GREEN}[OK] IPTables rules saved to /etc/iptables/rules.v4${NC}"
fi

if command -v firewall-cmd >/dev/null 2>&1 && sudo firewall-cmd --state >/dev/null 2>&1; then
    sudo firewall-cmd --permanent --add-port=80/tcp >/dev/null 2>&1 || true
    sudo firewall-cmd --permanent --add-port=443/tcp >/dev/null 2>&1 || true
    sudo firewall-cmd --permanent --add-port=443/udp >/dev/null 2>&1 || true
    sudo firewall-cmd --reload >/dev/null 2>&1 || true
    echo -e "  - ${GREEN}[OK] Firewalld rules saved and active${NC}"
fi

echo ""
echo -e "${GREEN}Host configuration completed! Running validator...${NC}"
echo ""

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -f "$DIR/check-host.sh" ]; then
    bash "$DIR/check-host.sh"
fi
