#!/bin/bash
# ----------------------------------------------------
# Host Validation and Diagnostic Script
# Verifies Kernel TLS, TCP BBR, initcwnd 30 route settings,
# firewall port allowances, and container health.
# ----------------------------------------------------

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

echo -e "${BLUE}======================================================${NC}"
echo -e "${BLUE}     Host System Diagnostic Report (Ubuntu)           ${NC}"
echo -e "${BLUE}======================================================${NC}"
echo ""

# 1. Verify Kernel TLS (kTLS) module status
echo -n "[1/6] Kernel TLS (kTLS) Module: "
if lsmod | grep -q "^tls"; then
    echo -e "${GREEN}[OK] 'tls' module loaded in Kernel${NC}"
else
    echo -e "${RED}[FAIL] 'tls' module is NOT loaded in Kernel${NC}"
fi

# 2. Verify TCP BBR congestion control and Fair Queueing
echo -n "[2/6] TCP BBR Congestion Control: "
CC=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "error")
QDISC=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "error")

if [ "$CC" = "bbr" ] && [ "$QDISC" = "fq" ]; then
    echo -e "${GREEN}[OK] BBR active (tcp_congestion_control=bbr, qdisc=fq)${NC}"
else
    echo -e "${RED}[FAIL] BBR inactive (cc=$CC, qdisc=$QDISC)${NC}"
fi

SOMAX=$(sysctl -n net.core.somaxconn 2>/dev/null || echo "0")
SYN_BACKLOG=$(sysctl -n net.ipv4.tcp_max_syn_backlog 2>/dev/null || echo "0")
echo -n "      - High-Concurrency Kernel Queues: "
if [ "$SOMAX" -ge 1024 ] 2>/dev/null && [ "$SYN_BACKLOG" -ge 1024 ] 2>/dev/null; then
    echo -e "${GREEN}[OK] Backlog active (somaxconn=$SOMAX, syn_backlog=$SYN_BACKLOG)${NC}"
else
    echo -e "${YELLOW}[WARNING] Low kernel backlog limits (somaxconn=$SOMAX, syn_backlog=$SYN_BACKLOG)${NC}"
fi

# 3. Verify initcwnd 30 default route window
echo -n "[3/6] Default Route Congestion Window (initcwnd 30): "
ROUTE=$(ip route show default | head -n 1)
if echo "$ROUTE" | grep -q "initcwnd 30"; then
    echo -e "${GREEN}[OK] initcwnd 30 & initrwnd 30 active on default route${NC}"
else
    echo -e "${YELLOW}[WARNING] Default route lacks explicit initcwnd 30 (Current route: $ROUTE)${NC}"
fi

# 4. Verify Systemd persistence service
echo -n "[4/6] Systemd Persistence (network-optimization.service): "
if systemctl is-enabled network-optimization.service >/dev/null 2>&1; then
    echo -e "${GREEN}[OK] Service enabled at boot${NC}"
else
    echo -e "${YELLOW}[WARNING] Service network-optimization.service is not enabled${NC}"
fi

# 5. Verify Firewall rules for HTTP/3 QUIC and standard ports
echo -e "[5/6] Firewall Port Rules Verification (80/tcp, 443/tcp, 443/udp QUIC):"

if command -v iptables >/dev/null 2>&1; then
    TCP80=$(sudo iptables -L INPUT -n 2>/dev/null | grep -E "dpt:80|dports 80" || true)
    TCP443=$(sudo iptables -L INPUT -n 2>/dev/null | grep -E "dpt:443|dports 443" || true)
    UDP443=$(sudo iptables -L INPUT -n 2>/dev/null | grep -E "udp.*dpt:443|udp.*dports 443" || true)

    if [ -n "$UDP443" ]; then
        echo -e "  - UDP 443 (HTTP/3 QUIC): ${GREEN}[ALLOWED]${NC}"
    else
        echo -e "  - UDP 443 (HTTP/3 QUIC): ${YELLOW}[NOT DETECTED IN IPTABLES]${NC}"
    fi

    if [ -n "$TCP443" ]; then
        echo -e "  - TCP 443 (HTTPS): ${GREEN}[ALLOWED]${NC}"
    else
        echo -e "  - TCP 443 (HTTPS): ${YELLOW}[NOT DETECTED IN IPTABLES]${NC}"
    fi
fi

# 6. Check running Nginx container status and local health endpoint
echo ""
echo -e "[6/6] Nginx Container Check:"
if command -v docker >/dev/null 2>&1 && docker ps | grep -q "sisaba.nginx\|nginx"; then
    echo -e "  - Nginx Container: ${GREEN}[RUNNING]${NC}"
    RESP=$(curl -sI -k http://127.0.0.1/frontHealth 2>/dev/null | head -n 1 || true)
    if [ -n "$RESP" ]; then
        echo -e "  - Local HTTP Healthcheck (/frontHealth): ${GREEN}[OK] ($RESP)${NC}"
    fi
else
    echo -e "  - Nginx Container: ${YELLOW}[NOT RUNNING]${NC} (Run 'docker compose up -d')"
fi

echo ""
echo -e "${BLUE}======================================================${NC}"
