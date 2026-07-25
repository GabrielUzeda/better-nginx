#!/bin/bash
# ----------------------------------------------------
# Client-Side Diagnostic & Validation Script
# Tests remote Nginx stack performance, TLS 1.3,
# Alt-Svc headers, TTFB latency, and UDP 443 HTTP/3 connectivity.
# ----------------------------------------------------

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Determine domain from argument, .env file, or fallback default
TARGET_DOMAIN="$1"
if [ -z "$TARGET_DOMAIN" ] && [ -f ".env" ]; then
    TARGET_DOMAIN=$(grep -E "^DOMAIN=" .env | cut -d '=' -f2 | tr -d ' "\r\n')
fi
if [ -z "$TARGET_DOMAIN" ]; then
    TARGET_DOMAIN="astralpharaoh.servegame.com"
fi

echo -e "${BLUE}======================================================${NC}"
echo -e "${BLUE}   Client-Side Edge Diagnostic Tool                   ${NC}"
echo -e "${BLUE}   Target: https://${TARGET_DOMAIN}${NC}"
echo -e "${BLUE}======================================================${NC}"
echo ""

# 1. DNS Resolution Test
echo -n "[1/5] Testing DNS Resolution for ${TARGET_DOMAIN}... "
IP=$(getent ahosts "$TARGET_DOMAIN" 2>/dev/null | head -n 1 | awk '{print $1}')
if [ -n "$IP" ]; then
    echo -e "${GREEN}[OK] Resolved to IP: ${IP}${NC}"
else
    echo -e "${RED}[FAIL] Could not resolve hostname ${TARGET_DOMAIN}${NC}"
    echo -e "  ${YELLOW}💡 Possible Causes / Solutions:${NC}"
    echo -e "     - DDNS service (No-IP/DuckDNS) is not updated with your server IP."
    echo -e "     - Local DNS cache issue. Try 'nslookup ${TARGET_DOMAIN}' or 'dig ${TARGET_DOMAIN}'."
    exit 1
fi

# 2. HTTP Port 80 & HTTPS Redirect Test
echo -n "[2/5] Testing HTTP (Port 80) & Redirect to HTTPS... "
HTTP_STATUS=$(curl -sI -o /dev/null -w "%{http_code}" --connect-timeout 5 "http://${TARGET_DOMAIN}/" 2>/dev/null || echo "000")

if [ "$HTTP_STATUS" = "301" ] || [ "$HTTP_STATUS" = "302" ] || [ "$HTTP_STATUS" = "200" ]; then
    echo -e "${GREEN}[OK] HTTP Port 80 responded with status code ${HTTP_STATUS}${NC}"
else
    echo -e "${RED}[FAIL] HTTP Port 80 unreachable (Status: ${HTTP_STATUS})${NC}"
    echo -e "  ${YELLOW}💡 Possible Causes / Solutions:${NC}"
    echo -e "     - Oracle Cloud Security List: Check if Ingress Rule for TCP Port 80 is allowed."
    echo -e "     - Host Firewall: Run 'sudo ./setup-host.sh' on the server to open UFW/IPTables."
    echo -e "     - Docker: Ensure container is running ('docker compose up -d')."
fi

# 3. HTTPS (Port 443 TCP), TLS 1.3 & SSL Certificate Test
echo -n "[3/5] Testing HTTPS (Port 443), TLS 1.3 & SSL Certificate... "
HTTPS_STATUS=$(curl -sI -o /dev/null -w "%{http_code}" --connect-timeout 5 "https://${TARGET_DOMAIN}/" 2>/dev/null || echo "000")
HTTPS_INFO=$(curl -sIv --connect-timeout 5 "https://${TARGET_DOMAIN}/" 2>&1)

if [ "$HTTPS_STATUS" = "200" ]; then
    echo -e "${GREEN}[OK] HTTPS Port 443 OK (Status 200)${NC}"
    if echo "$HTTPS_INFO" | grep -q "TLSv1.3"; then
        echo -e "      - TLS Version: ${GREEN}TLS 1.3 Active${NC}"
    else
        echo -e "      - TLS Version: ${YELLOW}TLS 1.2 (TLS 1.3 recommended)${NC}"
    fi
else
    echo -e "${RED}[FAIL] HTTPS connection failed (Status: ${HTTPS_STATUS})${NC}"
    echo -e "  ${YELLOW}💡 Possible Causes / Solutions:${NC}"
    echo -e "     - Oracle Cloud Security List: Ingress Rule for TCP Port 443 missing."
    echo -e "     - Let's Encrypt SSL: Wait 1-2 minutes for ACME module to issue initial certs."
    echo -e "     - Check container logs on server: 'docker logs sisaba.nginx'."
fi

# 4. Alt-Svc Header & HTTP/3 Advertisement Test
echo -n "[4/5] Testing Alt-Svc Header (HTTP/3 QUIC Advertisement)... "
ALT_SVC=$(curl -sI --connect-timeout 5 "https://${TARGET_DOMAIN}/" | grep -i "alt-svc" | tr -d '\r')

if echo "$ALT_SVC" | grep -q "h3="; then
    echo -e "${GREEN}[OK] Alt-Svc Header present: ${ALT_SVC}${NC}"
else
    echo -e "${YELLOW}[WARNING] Alt-Svc header missing in response${NC}"
    echo -e "  ${YELLOW}💡 Solution:${NC} Ensure 'add_header Alt-Svc' is configured in nginx.conf.template."
fi

# 5. Performance Metrics (TTFB & Latency Breakdown)
echo ""
echo -e "${BLUE}[5/5] Performance & Latency Metrics (Time-To-First-Byte):${NC}"
METRICS=$(curl -w "DNS Lookup: %{time_namelookup}s\nTCP Connect: %{time_connect}s\nTLS Handshake: %{time_appconnect}s\nTTFB (First Byte): %{time_starttransfer}s\nTotal Time: %{time_total}s\n" \
     -so /dev/null --connect-timeout 5 "https://${TARGET_DOMAIN}/" 2>/dev/null)

if [ -n "$METRICS" ]; then
    echo "$METRICS" | while read -r line; do
        echo -e "   ⚡ $line"
    done
fi

# 6. UDP 443 / HTTP/3 Connectivity Check & Common Troubleshooting
echo ""
echo -e "${BLUE}======================================================${NC}"
echo -e "${BLUE}   HTTP/3 (QUIC / UDP 443) & Browser Verification     ${NC}"
echo -e "${BLUE}======================================================${NC}"

if command -v docker >/dev/null 2>&1; then
    echo -n "Testing HTTP/3 QUIC via Docker (ymuski/curl-http3)... "
    H3_TEST=$(docker run --rm ymuski/curl-http3 curl -sI --http3 "https://${TARGET_DOMAIN}/" 2>/dev/null | head -n 1 || true)
    if echo "$H3_TEST" | grep -q "HTTP/3 200\|HTTP/3"; then
        echo -e "${GREEN}[OK] HTTP/3 QUIC successfully negotiated! ($H3_TEST)${NC}"
    else
        echo -e "${YELLOW}[NOT CONFIRMED] UDP 443 did not respond to HTTP/3 test directly.${NC}"
        echo -e "  ${YELLOW}⚠️  Common Cause - Oracle Cloud Security List (OCI):${NC}"
        echo -e "     Oracle Cloud blocks UDP Port 443 by default in VCN Security Lists."
        echo -e "     To fix this:"
        echo -e "     1. Go to Oracle Cloud Console -> Networking -> Virtual Cloud Networks."
        echo -e "     2. Select your VCN -> Security Lists -> Ingress Rules."
        echo -e "     3. Add Ingress Rule: Source=0.0.0.0/0, IP Protocol=UDP, Destination Port=443."
    fi
else
    echo -e "💡 ${YELLOW}Tip:${NC} Install Docker locally or test HTTP/3 directly in your browser."
fi

echo ""
echo -e "${BLUE}======================================================${NC}"
echo -e "${BLUE} 🌐 How to Verify HTTP/3 Protocol in Browser DevTools: ${NC}"
echo -e "${BLUE}======================================================${NC}"
echo -e " 1. Open Google Chrome, Microsoft Edge, or Firefox."
echo -e " 2. Navigate to: https://${TARGET_DOMAIN}/"
echo -e " 3. Press F12 to open Developer Tools and select the 'Network' tab."
echo -e " 4. Right-click any table column header and check 'Protocol'."
echo -e " 5. On first load, it will display 'h2' (HTTP/2)."
echo -e " 6. Press F5 (Reload). It will switch to 'h3' (HTTP/3 QUIC)."
echo -e "${BLUE}======================================================${NC}"
