#!/usr/bin/env bash
# ==============================================================================
# BETTER-NGINX TERMINAL USER INTERFACE (TUI) CONFIGURATOR
# Interactive configuration manager with auto hardware tuning & tabbed UI
# ==============================================================================

set -u

# ------------------------------------------------------------------------------
# THEME & ANSI COLOR PALETTE
# ------------------------------------------------------------------------------
C_RESET="\033[0m"
C_BOLD="\033[1m"
C_DIM="\033[2m"
C_ITALIC="\033[3m"
C_UNDER="\033[4m"

# Palette
C_CYAN="\033[38;5;39m"
C_BLUE="\033[38;5;33m"
C_MAGENTA="\033[38;5;141m"
C_GREEN="\033[38;5;48m"
C_YELLOW="\033[38;5;214m"
C_RED="\033[38;5;196m"
C_GRAY="\033[38;5;244m"
C_DARK_GRAY="\033[38;5;238m"
C_WHITE="\033[38;5;255m"

# Backgrounds
BG_CYAN="\033[48;5;39m\033[38;5;232m"
BG_MAGENTA="\033[48;5;141m\033[38;5;232m"
BG_GREEN="\033[48;5;48m\033[38;5;232m"
BG_YELLOW="\033[48;5;214m\033[38;5;232m"
BG_DARK="\033[48;5;236m\033[38;5;255m"
BG_ACTIVE="\033[48;5;33m\033[38;5;255m"

# Box Drawing Characters
BOX_TL="┌"
BOX_TR="┐"
BOX_BL="└"
BOX_BR="┘"
BOX_H="─"
BOX_V="│"
BOX_T_RIGHT="├"
BOX_T_LEFT="┤"

# ------------------------------------------------------------------------------
# HARDWARE DETECTION (Locale-Independent)
# ------------------------------------------------------------------------------
detect_hardware() {
    HARDWARE_CPU_CORES=$(nproc 2>/dev/null || echo 1)
    
    if [ -f /proc/meminfo ]; then
        HARDWARE_RAM_MB=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 1024)
    else
        HARDWARE_RAM_MB=$(LC_ALL=C free -m 2>/dev/null | awk '/^Mem:/ {print $2}' || echo 1024)
    fi
    
    # Fallback safety
    [ -z "$HARDWARE_RAM_MB" ] || [ "$HARDWARE_RAM_MB" -eq 0 ] && HARDWARE_RAM_MB=1024
    
    HARDWARE_RAM_GB=$(awk "BEGIN {printf \"%.1f\", $HARDWARE_RAM_MB/1024}")
    HARDWARE_ULIMIT=$(ulimit -n 2>/dev/null || echo 1024)
    HARDWARE_ARCH=$(uname -m 2>/dev/null || echo "x86_64")
}

# Run initial detection
detect_hardware

# ------------------------------------------------------------------------------
# GLOBAL STATE & INITIAL VARIABLES
# ------------------------------------------------------------------------------
CURRENT_TAB=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"
NGINX_TEMPLATE_FILE="$SCRIPT_DIR/nginx.conf.template"
NGINX_OUTPUT_FILE="$SCRIPT_DIR/nginx/conf.d/default.conf"

# Domain & SSL Settings
DOMAIN="exemplo.com.br"
LETSENCRYPT_EMAIL="admin@exemplo.com.br"
# Feature badges are detected from the running system, never hardcoded
HTTP3_ENABLED="off"; ss -ulnp 2>/dev/null | grep -q ':443' && HTTP3_ENABLED="on"
KTLS_ENABLED="off"; grep -q '^tls ' /proc/modules 2>/dev/null && KTLS_ENABLED="on"
IFACE="$(ip route show default 2>/dev/null | awk '{print $5; exit}')"
if command -v ethtool >/dev/null 2>&1 && [ -n "$IFACE" ] && ethtool -k "$IFACE" 2>/dev/null | grep -q 'tx-udp-segmentation: on'; then
    UDP_GSO_STATE="hardware (${IFACE})"
elif [ -n "$IFACE" ]; then
    UDP_GSO_STATE="software/kernel (${IFACE} sem offload)"
else
    UDP_GSO_STATE="indisponivel"
fi
SUBDOMAINS="api app auth"

# Reverse Proxy Config
PROXY_ENABLED="off"
PROXY_TARGET="http://127.0.0.1:3000"
PROXY_WEBSOCKET="on"
PROXY_CONNECT_TIMEOUT="60s"
PROXY_READ_TIMEOUT="60s"
PROXY_SEND_TIMEOUT="60s"

# Performance Mode: "default" (Optimized Repo Baseline), "auto" (Hardware Auto-Tune), "manual"
PERF_MODE="default"

# 1. Core Concurrency (Repo Optimized Defaults)
WORKER_PROCESSES="auto"
WORKER_CONNECTIONS="4096"
WORKER_RLIMIT_NOFILE="65535"
MULTI_ACCEPT="on"

# 2. Network & TCP Zero-Copy
SENDFILE="on"
TCP_NOPUSH="on"
TCP_NODELAY="on"

# 3. Connection Management & Timeouts
KEEPALIVE_TIMEOUT="30s"
KEEPALIVE_REQUESTS="10000"
RESET_TIMEDOUT_CONNECTION="on"
CLIENT_BODY_TIMEOUT="10s"
CLIENT_HEADER_TIMEOUT="10s"
SEND_TIMEOUT="5s"

# 4. Compression
GZIP_ENABLED="on"
GZIP_COMP_LEVEL="5"
GZIP_MIN_LENGTH="1024"
GZIP_TYPES="text/plain text/css application/json application/javascript text/xml application/xml image/svg+xml"

# 5. Open File Cache
OPEN_FILE_CACHE_MAX="10000"
OPEN_FILE_CACHE_INACTIVE="30s"
OPEN_FILE_CACHE_VALID="60s"
OPEN_FILE_CACHE_MIN_USES="2"
OPEN_FILE_CACHE_ERRORS="on"

# 6. Buffering & I/O
CLIENT_BODY_BUFFER_SIZE="128k"
CLIENT_MAX_BODY_SIZE="50M"
PROXY_REQUEST_BUFFERING="off"
ACCESS_LOG_BUFFER="64k"
ACCESS_LOG_FLUSH="5s"

# ------------------------------------------------------------------------------
# LOAD & AUTO-TUNE FUNCTIONS
# ------------------------------------------------------------------------------
load_env_config() {
    if [ -f "$ENV_FILE" ]; then
        while IFS='=' read -r key value || [ -n "$key" ]; do
            [[ "$key" =~ ^#.*$ ]] && continue
            [[ -z "$key" ]] && continue
            key=$(echo "$key" | xargs)
            value=$(echo "$value" | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")
            
            case "$key" in
                DOMAIN) DOMAIN="$value" ;;
                LETSENCRYPT_EMAIL) LETSENCRYPT_EMAIL="$value" ;;
                PROXY_TARGET) PROXY_TARGET="$value" ;;
                PROXY_ENABLED) PROXY_ENABLED="$value" ;;
                PERF_MODE) PERF_MODE="$value" ;;
                WORKER_CONNECTIONS) WORKER_CONNECTIONS="$value" ;;
                WORKER_RLIMIT_NOFILE) WORKER_RLIMIT_NOFILE="$value" ;;
                KEEPALIVE_TIMEOUT) KEEPALIVE_TIMEOUT="$value" ;;
                OPEN_FILE_CACHE_MAX) OPEN_FILE_CACHE_MAX="$value" ;;
            esac
        done < "$ENV_FILE"
    fi
}

apply_auto_hardware_tuning() {
    WORKER_PROCESSES="auto"
    
    if [ "$HARDWARE_RAM_MB" -lt 2000 ]; then
        # Low RAM (< 2GB)
        WORKER_CONNECTIONS="2048"
        WORKER_RLIMIT_NOFILE="32768"
        OPEN_FILE_CACHE_MAX="5000"
        CLIENT_BODY_BUFFER_SIZE="64k"
        ACCESS_LOG_BUFFER="32k"
    elif [ "$HARDWARE_RAM_MB" -lt 8000 ]; then
        # Medium RAM (2GB - 8GB)
        WORKER_CONNECTIONS="4096"
        WORKER_RLIMIT_NOFILE="65535"
        OPEN_FILE_CACHE_MAX="10000"
        CLIENT_BODY_BUFFER_SIZE="128k"
        ACCESS_LOG_BUFFER="64k"
    else
        # High RAM (> 8GB)
        WORKER_CONNECTIONS="8192"
        WORKER_RLIMIT_NOFILE="1048576"
        OPEN_FILE_CACHE_MAX="20000"
        CLIENT_BODY_BUFFER_SIZE="256k"
        ACCESS_LOG_BUFFER="128k"
    fi
    
    MULTI_ACCEPT="on"
    SENDFILE="on"
    TCP_NOPUSH="on"
    TCP_NODELAY="on"
    
    KEEPALIVE_TIMEOUT="65s"
    KEEPALIVE_REQUESTS="1000"
    RESET_TIMEDOUT_CONNECTION="on"
    CLIENT_BODY_TIMEOUT="10s"
    CLIENT_HEADER_TIMEOUT="10s"
    SEND_TIMEOUT="5s"
    
    GZIP_ENABLED="on"
    GZIP_COMP_LEVEL="5"
    GZIP_MIN_LENGTH="256"
    
    OPEN_FILE_CACHE_INACTIVE="30s"
    OPEN_FILE_CACHE_VALID="60s"
    OPEN_FILE_CACHE_MIN_USES="2"
    OPEN_FILE_CACHE_ERRORS="on"
    
    PROXY_REQUEST_BUFFERING="off"
    ACCESS_LOG_FLUSH="5s"
}

apply_default_tuning() {
    # Default = Baseline de Alta Performance Otimizado do Repositório (better-nginx)
    WORKER_PROCESSES="auto"
    WORKER_CONNECTIONS="4096"
    WORKER_RLIMIT_NOFILE="65535"
    MULTI_ACCEPT="on"
    
    SENDFILE="on"
    TCP_NOPUSH="on"
    TCP_NODELAY="on"
    
    KEEPALIVE_TIMEOUT="30s"
    KEEPALIVE_REQUESTS="10000"
    RESET_TIMEDOUT_CONNECTION="on"
    CLIENT_BODY_TIMEOUT="10s"
    CLIENT_HEADER_TIMEOUT="10s"
    SEND_TIMEOUT="5s"
    
    GZIP_ENABLED="on"
    GZIP_COMP_LEVEL="5"
    GZIP_MIN_LENGTH="1024"
    
    OPEN_FILE_CACHE_MAX="10000"
    OPEN_FILE_CACHE_INACTIVE="30s"
    OPEN_FILE_CACHE_VALID="60s"
    OPEN_FILE_CACHE_MIN_USES="2"
    OPEN_FILE_CACHE_ERRORS="on"
    
    CLIENT_BODY_BUFFER_SIZE="128k"
    CLIENT_MAX_BODY_SIZE="50M"
    PROXY_REQUEST_BUFFERING="off"
    ACCESS_LOG_BUFFER="64k"
    ACCESS_LOG_FLUSH="5s"
}

# ------------------------------------------------------------------------------
# TUI RENDER ENGINE
# ------------------------------------------------------------------------------
clear_screen() {
    clear
}

draw_header() {
    echo -e "${C_CYAN}${BOX_TL}$(printf '─%.0s' {1..78})${BOX_TR}${C_RESET}"
    echo -e "${C_CYAN}${BOX_V}${C_RESET} ${C_BOLD}${C_WHITE}⚡ BETTER-NGINX TUI CONFIGURATOR ${C_RESET}${C_GRAY}v1.0${C_RESET} | ${C_GREEN}Hardware Auto-Tuner & Proxy Manager${C_RESET} ${C_CYAN}${BOX_V}${C_RESET}"
    echo -e "${C_CYAN}${BOX_T_RIGHT}$(printf '─%.0s' {1..78})${BOX_T_LEFT}${C_RESET}"
    
    # Draw Tab Bar
    local t1_style="${C_GRAY} [1] ⚡ Performance ${C_RESET}"
    local t2_style="${C_GRAY} [2] 🔄 Reverse Proxy ${C_RESET}"
    local t3_style="${C_GRAY} [3] 🌐 Domínios ${C_RESET}"
    local t4_style="${C_GRAY} [4] ⚙️ Aplicar & Status ${C_RESET}"
    
    case $CURRENT_TAB in
        1) t1_style="${BG_CYAN}${C_BOLD} [1] ⚡ Performance ${C_RESET}" ;;
        2) t2_style="${BG_CYAN}${C_BOLD} [2] 🔄 Reverse Proxy ${C_RESET}" ;;
        3) t3_style="${BG_CYAN}${C_BOLD} [3] 🌐 Domínios ${C_RESET}" ;;
        4) t4_style="${BG_CYAN}${C_BOLD} [4] ⚙️ Aplicar & Status ${C_RESET}" ;;
    esac
    
    echo -e "${C_CYAN}${BOX_V}${C_RESET}${t1_style}${t2_style}${t3_style}${t4_style}  ${C_CYAN}${BOX_V}${C_RESET}"
    echo -e "${C_CYAN}${BOX_BL}$(printf '─%.0s' {1..78})${BOX_BR}${C_RESET}"
    echo ""
}

draw_footer() {
    echo ""
    echo -e "${C_DARK_GRAY}$(printf '─%.0s' {1..80})${C_RESET}"
    echo -e "${C_BOLD}Atalhos:${C_RESET} ${C_CYAN}[1-4]${C_RESET} Navegar Abas | ${C_YELLOW}[m]${C_RESET} Alternar Modo Perf | ${C_MAGENTA}[e]${C_RESET} Editar | ${C_GREEN}[s]${C_RESET} Salvar .env | ${C_RED}[q]${C_RESET} Sair"
}

# ------------------------------------------------------------------------------
# TAB 1: PERFORMANCE
# ------------------------------------------------------------------------------
render_tab_performance() {
    echo -e "${C_BOLD}${C_WHITE}Aba 1: Configurações de Desempenho & Hardware Auto-Tune${C_RESET}"
    echo -e "${C_GRAY}Ajustes finos de concorrência, kernel, TCP, compressão e cache em memória${C_RESET}"
    echo ""
    
    local m_def="Default (Optimized Repo)"
    local m_auto="Auto (Hardware Tune)"
    local m_man="Manual"
    
    case "$PERF_MODE" in
        default) m_def="${BG_YELLOW}${C_BOLD} Default (Optimized Repo) ${C_RESET}" ;;
        auto)    m_auto="${BG_GREEN}${C_BOLD} Auto (Hardware Tune) ${C_RESET}" ;;
        manual)  m_man="${BG_MAGENTA}${C_BOLD} Manual ${C_RESET}" ;;
    esac
    
    echo -e "${C_CYAN}Modo Ativo:${C_RESET} [ ${m_def} ] [ ${m_auto} ] [ ${m_man} ]"
    echo ""
    
    # Hardware Card
    echo -e "${C_BLUE}${BOX_TL}── Detectado no Servidor Host ──────────────────────────────────────────${BOX_TR}${C_RESET}"
    echo -e "${C_BLUE}${BOX_V}${C_RESET}  🖥️  ${C_BOLD}CPU Cores:${C_RESET} ${C_YELLOW}${HARDWARE_CPU_CORES}${C_RESET} vCPU/Cores (${HARDWARE_ARCH})"
    echo -e "${C_BLUE}${BOX_V}${C_RESET}  🧠  ${C_BOLD}Memória RAM:${C_RESET} ${C_YELLOW}${HARDWARE_RAM_GB} GB${C_RESET} (${HARDWARE_RAM_MB} MB total)"
    echo -e "${C_BLUE}${BOX_V}${C_RESET}  📂  ${C_BOLD}File Descriptors (ulimit -n):${C_RESET} ${C_YELLOW}${HARDWARE_ULIMIT}${C_RESET}"
    echo -e "${C_BLUE}${BOX_BL}$(printf '─%.0s' {1..72})${BOX_BR}${C_RESET}"
    echo ""
    
    # Performance Groups
    echo -e "${C_BOLD}${C_CYAN}Parâmetros de Concorrência & Sistema:${C_RESET}"
    
    echo -e "\n${C_BOLD}1. Processamento e Concorrência (Core)${C_RESET}"
    echo -e "   • worker_processes ${C_GREEN}${WORKER_PROCESSES}${C_RESET};  (instancia 1 worker por CPU core)"
    echo -e "   • worker_connections ${C_GREEN}${WORKER_CONNECTIONS}${C_RESET};  (máximo de conexões por worker)"
    echo -e "   • worker_rlimit_nofile ${C_GREEN}${WORKER_RLIMIT_NOFILE}${C_RESET};  (limite de descritores no SO)"
    echo -e "   • multi_accept ${C_GREEN}${MULTI_ACCEPT}${C_RESET};  (aceita todas as novas conexões de uma vez)"
    
    echo -e "\n${C_BOLD}2. Eficiência de Rede e TCP (Zero-Copy)${C_RESET}"
    echo -e "   • sendfile ${C_GREEN}${SENDFILE}${C_RESET};  (Zero-Copy via chamada de sistema do Kernel)"
    echo -e "   • tcp_nopush ${C_GREEN}${TCP_NOPUSH}${C_RESET};  (agrupa cabeçalhos HTTP e arquivo no mesmo pacote TCP)"
    echo -e "   • tcp_nodelay ${C_GREEN}${TCP_NODELAY}${C_RESET};  (desativa Nagle para envio imediato de pacotes)"
    
    echo -e "\n${C_BOLD}3. Gestão de Conexões e Timeouts${C_RESET}"
    echo -e "   • keepalive_timeout ${C_GREEN}${KEEPALIVE_TIMEOUT}${C_RESET}; keepalive_requests ${C_GREEN}${KEEPALIVE_REQUESTS}${C_RESET};"
    echo -e "   • reset_timedout_connection ${C_GREEN}${RESET_TIMEDOUT_CONNECTION}${C_RESET};  (envia TCP RST imediato para liberar RAM)"
    echo -e "   • client_body_timeout ${C_GREEN}${CLIENT_BODY_TIMEOUT}${C_RESET}; send_timeout ${C_GREEN}${SEND_TIMEOUT}${C_RESET};"
    
    echo -e "\n${C_BOLD}4. Compactação e Banners de Payload (Gzip)${C_RESET}"
    echo -e "   • gzip ${C_GREEN}${GZIP_ENABLED}${C_RESET}; gzip_comp_level ${C_GREEN}${GZIP_COMP_LEVEL}${C_RESET}; gzip_min_length ${C_GREEN}${GZIP_MIN_LENGTH}${C_RESET};"
    
    echo -e "\n${C_BOLD}5. Cache de Sistema de Arquivos (Open File Cache)${C_RESET}"
    echo -e "   • open_file_cache ${C_GREEN}max=${OPEN_FILE_CACHE_MAX} inactive=${OPEN_FILE_CACHE_INACTIVE}${C_RESET};"
    echo -e "   • open_file_cache_valid ${C_GREEN}${OPEN_FILE_CACHE_VALID}${C_RESET}; open_file_cache_min_uses ${C_GREEN}${OPEN_FILE_CACHE_MIN_USES}${C_RESET};"
    
    echo -e "\n${C_BOLD}6. Buffering e I/O de Disco${C_RESET}"
    echo -e "   • client_body_buffer_size ${C_GREEN}${CLIENT_BODY_BUFFER_SIZE}${C_RESET}; client_max_body_size ${C_GREEN}${CLIENT_MAX_BODY_SIZE}${C_RESET};"
    echo -e "   • proxy_request_buffering ${C_GREEN}${PROXY_REQUEST_BUFFERING}${C_RESET};  (streaming sem gravar em disco)"
    echo -e "   • access_log buffer=${C_GREEN}${ACCESS_LOG_BUFFER}${C_RESET} flush=${C_GREEN}${ACCESS_LOG_FLUSH}${C_RESET};"
}

# ------------------------------------------------------------------------------
# TAB 2: REVERSE PROXY
# ------------------------------------------------------------------------------
render_tab_proxy() {
    echo -e "${C_BOLD}${C_WHITE}Aba 2: Configuração de Reverse Proxy & Upstream${C_RESET}"
    echo -e "${C_GRAY}Redirecionamento de tráfego para APIs, microsserviços ou containers Docker${C_RESET}"
    echo ""
    
    local status_badge="${C_RED}[ DESATIVADO - Servindo HTML estático/SPA ]${C_RESET}"
    if [ "$PROXY_ENABLED" = "on" ]; then
        status_badge="${C_GREEN}[ ATIVADO - Encaminhando para Upstream ]${C_RESET}"
    fi
    
    echo -e "Status do Reverse Proxy: ${status_badge}"
    echo ""
    
    echo -e "${C_CYAN}${BOX_TL}── Parâmetros de Encaminhamento Proxy ──────────────────────────────────${BOX_TR}${C_RESET}"
    echo -e "${C_CYAN}${BOX_V}${C_RESET}  📌 ${C_BOLD}Endereço Upstream:${C_RESET} ${C_YELLOW}${PROXY_TARGET}${C_RESET}"
    echo -e "${C_CYAN}${BOX_V}${C_RESET}  🔌 ${C_BOLD}Suporte a WebSockets:${C_RESET} ${C_GREEN}${PROXY_WEBSOCKET}${C_RESET} (Upgrade / Connection headers)"
    echo -e "${C_CYAN}${BOX_V}${C_RESET}  ⏱️  ${C_BOLD}Timeouts de Conexão:${C_RESET} Connect: ${C_GREEN}${PROXY_CONNECT_TIMEOUT}${C_RESET} | Read: ${C_GREEN}${PROXY_READ_TIMEOUT}${C_RESET}"
    echo -e "${C_CYAN}${BOX_BL}$(printf '─%.0s' {1..72})${BOX_BR}${C_RESET}"
    echo ""
    
    echo -e "${C_BOLD}Exemplos de Servidores de Aplicação:${C_RESET}"
    echo -e "  • Node.js / Next.js:    ${C_GRAY}http://127.0.0.1:3000${C_RESET}"
    echo -e "  • Python FastAPI:       ${C_GRAY}http://127.0.0.1:8000${C_RESET}"
    echo -e "  • Java Spring Boot:     ${C_GRAY}http://127.0.0.1:8080${C_RESET}"
    echo -e "  • Docker Container:     ${C_GRAY}http://host.docker.internal:8080${C_RESET}"
}

# ------------------------------------------------------------------------------
# TAB 3: DOMAINS & SUBDOMAINS
# ------------------------------------------------------------------------------
render_tab_domains() {
    echo -e "${C_BOLD}${C_WHITE}Aba 3: Domínio, Subdomínios & Segurança SSL/TLS${C_RESET}"
    echo -e "${C_GRAY}Gerenciamento de domínios, certificados Let's Encrypt ACME e modo Localhost${C_RESET}"
    echo ""
    
    local ssl_acme_badge="Produção (HTTPS + ACME)"
    local ssl_local_badge="Localhost / Dev (HTTP-Only)"
    
    if [ "${SSL_MODE:-acme}" = "acme" ]; then
        ssl_acme_badge="${BG_GREEN}${C_BOLD} Produção (HTTPS + ACME) ${C_RESET}"
    else
        ssl_local_badge="${BG_YELLOW}${C_BOLD} Localhost / Dev (HTTP-Only) ${C_RESET}"
    fi
    
    echo -e "${C_CYAN}Modo SSL/TLS:${C_RESET} [ ${ssl_acme_badge} ] [ ${ssl_local_badge} ]"
    echo -e "${C_DARK_GRAY}Atalhos de Preset:${C_RESET} ${C_GREEN}[p]${C_RESET} Preset Produção (HTTPS) | ${C_YELLOW}[l]${C_RESET} Preset Localhost (HTTP)"
    echo ""
    
    # Domain Validation Badge
    local dom_status="${C_GREEN}[ OK ]${C_RESET}"
    if [ "$DOMAIN" = "localhost" ] || [ "$DOMAIN" = "127.0.0.1" ]; then
        if [ "${SSL_MODE:-acme}" = "acme" ]; then
            dom_status="${C_RED}[ ⚠️ ALERTA: ACME requer FQDN público ]${C_RESET}"
        else
            dom_status="${C_YELLOW}[ Modo Localhost Ativo ]${C_RESET}"
        fi
    fi
    
    # Email Validation Badge
    local email_status="${C_GREEN}[ OK ]${C_RESET}"
    if [ "${SSL_MODE:-acme}" = "acme" ]; then
        if [ -z "$LETSENCRYPT_EMAIL" ] || [ "$LETSENCRYPT_EMAIL" = "admin@exemplo.com.br" ]; then
            email_status="${C_RED}[ 🚨 CAMPO OBRIGATÓRIO PARA ACME ]${C_RESET}"
        fi
    else
        email_status="${C_GRAY}[ ℹ️ Opcional no modo Localhost ]${C_RESET}"
    fi

    echo -e "${C_MAGENTA}${BOX_TL}── Configuração Principal de Domínio & SSL ─────────────────────────────${BOX_TR}${C_RESET}"
    echo -e "${C_MAGENTA}${BOX_V}${C_RESET}  🌐 ${C_BOLD}Domínio Principal (DOMAIN):${C_RESET} ${C_YELLOW}${DOMAIN}${C_RESET} ${dom_status}"
    echo -e "${C_MAGENTA}${BOX_V}${C_RESET}  📧 ${C_BOLD}Email Let's Encrypt:${C_RESET}       ${C_YELLOW}${LETSENCRYPT_EMAIL}${C_RESET} ${email_status}"
    echo -e "${C_MAGENTA}${BOX_V}${C_RESET}  🔒 ${C_BOLD}Segurança TLS:${C_RESET}              ${C_GREEN}TLS 1.2 + TLS 1.3${C_RESET} (Forward Secrecy)"
    echo -e "${C_MAGENTA}${BOX_V}${C_RESET}  🚀 ${C_BOLD}HTTP/3 (QUIC / UDP 443):${C_RESET}    ${C_GREEN}${HTTP3_ENABLED}${C_RESET}"
    echo -e "${C_MAGENTA}${BOX_V}${C_RESET}  ⚡ ${C_BOLD}Kernel TLS (kTLS):${C_RESET}          ${C_GREEN}${KTLS_ENABLED}${C_RESET}"
    echo -e "${C_MAGENTA}${BOX_V}${C_RESET}  🧵 ${C_BOLD}UDP GSO (quic_gso):${C_RESET}        ${C_CYAN}${UDP_GSO_STATE}${C_RESET}"
    echo -e "${C_MAGENTA}${BOX_V}${C_RESET}  🔀 ${C_BOLD}Subdomínios Habilitados:${C_RESET}    ${C_CYAN}${SUBDOMAINS}${C_RESET}"
    echo -e "${C_MAGENTA}${BOX_BL}$(printf '─%.0s' {1..72})${BOX_BR}${C_RESET}"
}

# ------------------------------------------------------------------------------
# TAB 4: APPLY & ACTIONS
# ------------------------------------------------------------------------------
render_tab_apply() {
    echo -e "${C_BOLD}${C_WHITE}Aba 4: Aplicar Configurações & Execução de Tarefas${C_RESET}"
    echo -e "${C_GRAY}Salvar parâmetros, testar sintaxe Nginx e aplicar otimizações do host${C_RESET}"
    echo ""
    
    echo -e "${C_BOLD}${C_CYAN}Comandos e Ações do Sistema:${C_RESET}"
    echo -e "  ${C_GREEN}[ s ]${C_RESET} Salvar estado atual em ${C_YELLOW}.env${C_RESET}"
    echo -e "  ${C_GREEN}[ t ]${C_RESET} Testar sintaxe do Nginx com ${C_YELLOW}docker compose exec nginx nginx -t${C_RESET}"
    echo -e "  ${C_GREEN}[ r ]${C_RESET} Reiniciar serviço Nginx (${C_YELLOW}docker compose restart${C_RESET})"
    echo -e "  ${C_GREEN}[ h ]${C_RESET} Executar script de otimização de rede do host (${C_YELLOW}setup-host.sh${C_RESET})"
    echo -e "  ${C_GREEN}[ c ]${C_RESET} Executar validador do host (${C_YELLOW}check-host.sh${C_RESET})"
    echo ""
    
    echo -e "${C_DARK_GRAY}${BOX_TL}── Preview Resumido da Configuração Nginx Otimizada ────────────────────${BOX_TR}${C_RESET}"
    echo -e "${C_DARK_GRAY}${BOX_V}${C_RESET} worker_processes ${WORKER_PROCESSES};"
    echo -e "${C_DARK_GRAY}${BOX_V}${C_RESET} worker_rlimit_nofile ${WORKER_RLIMIT_NOFILE};"
    echo -e "${C_DARK_GRAY}${BOX_V}${C_RESET} events { worker_connections ${WORKER_CONNECTIONS}; multi_accept ${MULTI_ACCEPT}; }"
    echo -e "${C_DARK_GRAY}${BOX_V}${C_RESET} http {"
    echo -e "${C_DARK_GRAY}${BOX_V}${C_RESET}     sendfile ${SENDFILE}; tcp_nopush ${TCP_NOPUSH}; tcp_nodelay ${TCP_NODELAY};"
    echo -e "${C_DARK_GRAY}${BOX_V}${C_RESET}     keepalive_timeout ${KEEPALIVE_TIMEOUT}; keepalive_requests ${KEEPALIVE_REQUESTS};"
    echo -e "${C_DARK_GRAY}${BOX_V}${C_RESET}     open_file_cache max=${OPEN_FILE_CACHE_MAX} inactive=${OPEN_FILE_CACHE_INACTIVE};"
    echo -e "${C_DARK_GRAY}${BOX_V}${C_RESET} }"
    echo -e "${C_DARK_GRAY}${BOX_BL}$(printf '─%.0s' {1..72})${BOX_BR}${C_RESET}"
}

apply_preset_production() {
    SSL_MODE="acme"
    if [ "$DOMAIN" = "localhost" ] || [ "$DOMAIN" = "127.0.0.1" ]; then
        read -rp "Digite o seu Domínio FQDN de Produção (ex: meu-site.com.br): " input_dom
        [ -n "$input_dom" ] && DOMAIN="$input_dom"
    fi
    if [ -z "$LETSENCRYPT_EMAIL" ] || [ "$LETSENCRYPT_EMAIL" = "admin@exemplo.com.br" ]; then
        read -rp "Digite o seu Email para o Let's Encrypt (ex: admin@meu-site.com.br): " input_email
        [ -n "$input_email" ] && LETSENCRYPT_EMAIL="$input_email"
    fi
    echo -e "${C_GREEN}Preset Produção (HTTPS + ACME Let's Encrypt) ativado!${C_RESET}"
    sleep 1
}

apply_preset_localhost() {
    SSL_MODE="localhost"
    DOMAIN="localhost"
    LETSENCRYPT_EMAIL=""
    echo -e "${C_YELLOW}Preset Localhost (HTTP-Only) ativado!${C_RESET}"
    sleep 1
}

# ------------------------------------------------------------------------------
# ACTIONS & HANDLERS
# ------------------------------------------------------------------------------
save_to_env() {
    if [ "${SSL_MODE:-acme}" = "acme" ]; then
        if [ -z "$LETSENCRYPT_EMAIL" ] || [ "$LETSENCRYPT_EMAIL" = "admin@exemplo.com.br" ]; then
            echo -e "\n${C_RED}🚨 ATENÇÃO: O Email do Let's Encrypt é OBRIGATÓRIO no modo Produção (HTTPS).${C_RESET}"
            read -rp "Informe o seu email válido para cadastro no Let's Encrypt: " input_email
            if [ -n "$input_email" ]; then
                LETSENCRYPT_EMAIL="$input_email"
            fi
        fi
    fi

    echo -e "\n${C_GREEN}>> Escrevendo configurações em .env...${C_RESET}"
    cat << EOF > "$ENV_FILE"
# Better-Nginx Environment Settings
DOMAIN=${DOMAIN}
LETSENCRYPT_EMAIL=${LETSENCRYPT_EMAIL}
SSL_MODE=${SSL_MODE:-acme}
PROXY_TARGET=${PROXY_TARGET}
PROXY_ENABLED=${PROXY_ENABLED}
PERF_MODE=${PERF_MODE}
WORKER_PROCESSES=${WORKER_PROCESSES}
WORKER_CONNECTIONS=${WORKER_CONNECTIONS}
WORKER_RLIMIT_NOFILE=${WORKER_RLIMIT_NOFILE}
MULTI_ACCEPT=${MULTI_ACCEPT}
SENDFILE=${SENDFILE}
TCP_NOPUSH=${TCP_NOPUSH}
TCP_NODELAY=${TCP_NODELAY}
KEEPALIVE_TIMEOUT=${KEEPALIVE_TIMEOUT}
KEEPALIVE_REQUESTS=${KEEPALIVE_REQUESTS}
OPEN_FILE_CACHE_MAX=${OPEN_FILE_CACHE_MAX}
CLIENT_BODY_BUFFER_SIZE=${CLIENT_BODY_BUFFER_SIZE}
EOF
    echo -e "${C_BOLD}${C_GREEN}Arquivo .env atualizado com sucesso!${C_RESET}"
    sleep 1.2
}

run_nginx_test() {
    echo -e "\n${C_YELLOW}>> Verificando sintaxe do Nginx...${C_RESET}"
    if command -v docker >/dev/null 2>&1; then
        docker compose exec nginx nginx -t 2>&1 || docker exec sisaba.nginx nginx -t 2>&1 || echo -e "${C_RED}Container Docker não encontrado ou inativo.${C_RESET}"
    else
        echo -e "${C_RED}Docker não encontrado.${C_RESET}"
    fi
    echo -e "\nPressione Enter para retornar ao menu..."
    read -r
}

run_host_script() {
    echo -e "\n${C_CYAN}>> Executando setup-host.sh...${C_RESET}"
    if [ -f "$SCRIPT_DIR/setup-host.sh" ]; then
        bash "$SCRIPT_DIR/setup-host.sh"
    else
        echo -e "${C_RED}Arquivo setup-host.sh não encontrado.${C_RESET}"
    fi
    echo -e "\nPressione Enter para retornar..."
    read -r
}

run_check_script() {
    echo -e "\n${C_CYAN}>> Executando check-host.sh...${C_RESET}"
    if [ -f "$SCRIPT_DIR/check-host.sh" ]; then
        bash "$SCRIPT_DIR/check-host.sh"
    else
        echo -e "${C_RED}Arquivo check-host.sh não encontrado.${C_RESET}"
    fi
    echo -e "\nPressione Enter para retornar..."
    read -r
}

toggle_perf_mode() {
    case "$PERF_MODE" in
        default)
            PERF_MODE="auto"
            apply_auto_hardware_tuning
            ;;
        auto)
            PERF_MODE="manual"
            ;;
        manual)
            PERF_MODE="default"
            apply_default_tuning
            ;;
    esac
}

prompt_edit_fields() {
    echo -e "\n${C_CYAN}== MODO DE EDICAO DE CAMPOS ==${C_RESET}"
    case $CURRENT_TAB in
        1)
            PERF_MODE="manual"
            read -rp "worker_connections [atual: $WORKER_CONNECTIONS]: " val
            [ -n "$val" ] && WORKER_CONNECTIONS="$val"
            read -rp "keepalive_timeout [atual: $KEEPALIVE_TIMEOUT]: " val
            [ -n "$val" ] && KEEPALIVE_TIMEOUT="$val"
            read -rp "open_file_cache max [atual: $OPEN_FILE_CACHE_MAX]: " val
            [ -n "$val" ] && OPEN_FILE_CACHE_MAX="$val"
            ;;
        2)
            read -rp "Ativar Reverse Proxy? (on/off) [atual: $PROXY_ENABLED]: " val
            [ -n "$val" ] && PROXY_ENABLED="$val"
            read -rp "Endereço Upstream [atual: $PROXY_TARGET]: " val
            [ -n "$val" ] && PROXY_TARGET="$val"
            ;;
        3)
            read -rp "Domínio Principal [atual: $DOMAIN]: " val
            [ -n "$val" ] && DOMAIN="$val"
            read -rp "Email Let's Encrypt [atual: $LETSENCRYPT_EMAIL]: " val
            [ -n "$val" ] && LETSENCRYPT_EMAIL="$val"
            read -rp "Subdomínios (espaço-separados) [atual: $SUBDOMAINS]: " val
            [ -n "$val" ] && SUBDOMAINS="$val"
            ;;
    esac
}

generate_rendered_nginx_conf() {
    echo -e "\n${C_GREEN}>> Compilando arquivo nginx/nginx.conf a partir de nginx.conf.template...${C_RESET}"
    mkdir -p "$SCRIPT_DIR/nginx"
    if command -v envsubst >/dev/null 2>&1; then
        DOMAIN="$DOMAIN" LETSENCRYPT_EMAIL="$LETSENCRYPT_EMAIL" envsubst '$DOMAIN $LETSENCRYPT_EMAIL' < "$NGINX_TEMPLATE_FILE" > "$NGINX_OUTPUT_FILE" 2>/dev/null || sed -e "s/\${DOMAIN}/$DOMAIN/g" -e "s/\${LETSENCRYPT_EMAIL}/$LETSENCRYPT_EMAIL/g" "$NGINX_TEMPLATE_FILE" > "$NGINX_OUTPUT_FILE"
    else
        sed -e "s/\${DOMAIN}/$DOMAIN/g" -e "s/\${LETSENCRYPT_EMAIL}/$LETSENCRYPT_EMAIL/g" "$NGINX_TEMPLATE_FILE" > "$NGINX_OUTPUT_FILE"
    fi
    echo -e "${C_BOLD}${C_GREEN}Arquivo nginx/nginx.conf gerado com sucesso!${C_RESET}"
    sleep 1.2
}

# ------------------------------------------------------------------------------
# MAIN LOOP
# ------------------------------------------------------------------------------
main() {
    load_env_config
    if [ "$PERF_MODE" = "auto" ]; then
        apply_auto_hardware_tuning
    elif [ "$PERF_MODE" = "default" ]; then
        apply_default_tuning
    fi

    # Non-interactive mode check
    if [ "${1:-}" = "--non-interactive" ] || [ "${1:-}" = "-y" ]; then
        echo -e "${C_GREEN}Executando Better-Nginx TUI em modo automático não interativo...${C_RESET}"
        apply_default_tuning
        save_to_env
        generate_rendered_nginx_conf
        exit 0
    fi

    while true; do
        clear_screen
        draw_header

        case $CURRENT_TAB in
            1) render_tab_performance ;;
            2) render_tab_proxy ;;
            3) render_tab_domains ;;
            4) render_tab_apply ;;
        esac

        draw_footer

        read -rsn1 key
        
        case "$key" in
            1) CURRENT_TAB=1 ;;
            2) CURRENT_TAB=2 ;;
            3) CURRENT_TAB=3 ;;
            4) CURRENT_TAB=4 ;;
            m|M) toggle_perf_mode ;;
            e|E) prompt_edit_fields ;;
            p|P) apply_preset_production ;;
            l|L) apply_preset_localhost ;;
            s|S) save_to_env ;;
            g|G) generate_rendered_nginx_conf ;;
            t|T) run_nginx_test ;;
            h|H) run_host_script ;;
            c|C) run_check_script ;;
            q|Q) 
                clear_screen
                echo -e "${C_GREEN}Better-Nginx TUI finalizado com sucesso!${C_RESET}"
                exit 0
                ;;
        esac
    done
}

main "$@"
