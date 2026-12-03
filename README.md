# 🚀 Nginx Edge Optimization Stack (HTTP/3 QUIC, kTLS Zero-Copy, BBR & Auto-SSL)

A high-performance Nginx infrastructure running in Docker featuring **HTTP/3 (QUIC)** with seamless fallback to **HTTP/2 and HTTP/1.1**, **Zero-Copy Kernel TLS (kTLS)**, **TCP BBR** congestion control optimization, initial congestion window tuning (**initcwnd 30**), **Gzip compression**, in-memory file descriptor caching, and **automatic TLS encryption with automated renewals via ACME (Let's Encrypt)**.

---

## 📋 System Requirements

- **Operating System**: Ubuntu 20.04 LTS, 22.04 LTS, or 24.04 LTS (or Linux Kernel 4.19+ for kTLS and BBR support).
- **Software**:
  - Docker `v20.10+`
  - Docker Compose `v2.0+`
  - Packages `curl` and `gettext-base` (`envsubst`)
- **Recommended Hardware**:
  - **For local compilation**: Minimum 1 vCPU / 1GB RAM (Recommended: 2+ vCPUs and 2GB+ RAM).
  - **Using pre-built image**: Minimum 1 vCPU / 512MB RAM.

> [!WARNING]
> ### ⏳ Notice on Initial Build Time
> The first execution of `docker compose up -d --build` compiles the dynamic ACME module (`ngx_http_acme_module`) using **Rust/Cargo** and **GCC/Alpine-SDK** in a multi-stage Docker build.
> - On resource-constrained machines such as micro instances (e.g. **Oracle Cloud `VM.Standard.E2.1.Micro`** with 1 vCPU / 1GB RAM), the compilation process can take up to **1917.1s (~32 minutes)**.
> - If you wish to **avoid compiling on the production server**, refer to the **"Alternatives: Using Pre-built Image"** section below to use images built locally or via CI/CD.

---

## 💡 Implemented Features and Optimizations

### ⚡ 1. Transport & Kernel Layer (Ubuntu Host)
- **Zero-Copy Kernel TLS (kTLS)**: TLS encryption is offloaded directly to the Linux Kernel via OpenSSL (`ssl_conf_command Options KTLS`), eliminating redundant buffer copies between user-space and kernel-space during `sendfile` transmissions.
- **TCP BBR + FQ**: Enables Google's **BBR (Bottleneck Bandwidth and RTT)** congestion control algorithm paired with *Fair Queueing* (`qdisc=fq`), maximizing throughput and reducing bufferbloat.
- **Initial Window of 30 Packets (`initcwnd 30` & `initrwnd 30`)**: Increases initial send/receive window sizes on the default route, allowing TLS handshakes and initial static assets to fit into the first Round-Trip Time (RTT).
- **High-Concurrency Socket Backlog**: Kernel queues expanded via `sysctl.conf` (`net.core.somaxconn=65535`, `net.ipv4.tcp_max_syn_backlog=65535`, `net.ipv4.ip_local_port_range=1024 65535`, `net.ipv4.tcp_tw_reuse=1`) to prevent dropped connections under extreme load spikes.
- **Auto-Configuration and Firewall Persistence**:
  - Automatically detects and opens ports **80/tcp (HTTP)**, **443/tcp (HTTPS)**, and **443/udp (HTTP/3 QUIC)** across **UFW**, **IPTables**, and **Firewalld**.
  - 100% persistence guaranteed via dedicated Systemd service (`network-optimization.service`), `/etc/modules`, and `/etc/sysctl.conf`.

### 🌐 2. Application Layer & High-Concurrency Tuning (Nginx)
- **HTTP/3 (QUIC over UDP)**: Native support for HTTP/3 over port `443/udp` with `reuseport`, `quic_gso` (batched UDP segmentation: fewer `sendmsg` calls; the kernel segments in software unless the NIC exposes `tx-udp-segmentation`), and `quic_retry` (UDP anti-amplification protection).
- **Worker & Epoll Concurrency Optimization**: Configured `worker_processes auto;`, `worker_rlimit_nofile 100000;`, `worker_connections 10000;`, `multi_accept off;`, and Docker container `ulimits: nofile: 100000` to maximize CPU throughput and avoid file descriptor exhaustion.
- **Notice on `multi_accept` Trade-offs**:
  - `multi_accept` is kept **`off` by default** to minimize TTFB latency (reducing response time from ~15ms down to ~0.6-2ms).
  - *How it works*: When `multi_accept` is `on`, a single Nginx worker thread attempts to accept *all* pending connections in the OS kernel queue in a single blocking loop. Under load or on servers with limited vCPUs, this single worker thread locks up while other CPU cores remain idle. Setting `multi_accept off` allows the OS kernel to balance incoming connections evenly across all worker CPU cores.
- **Socket Reclamation & Aggressive Timeouts**:
  - `reset_timedout_connection on;`: Sends TCP RST packets to immediately free socket RAM on timed out clients.
  - `keepalive_requests 10000;` & `keepalive_timeout 30s;`: Optimizes socket re-use while preventing zombie keepalive accumulation.
  - `client_body_timeout 10s;`, `client_header_timeout 10s;` & `send_timeout 5s;`: Reclaims workers stuck on slow or unresponsive clients.
- **DDoS & Traffic Rate Limiting**:
  - `limit_conn_zone` / `limit_conn conn_limit_per_ip 50;`: Restricts concurrent connections per IP.
  - `limit_req_zone` / `limit_req zone=req_limit_per_ip burst=40 nodelay;`: Protects application routes with 20r/s limit + burst capacity.
- **Security Hardening**: `server_tokens off;` hides Nginx version footprint across server headers and error pages.
- **Seamless HTTP/2 & HTTP/1.1 Fallback**: Clients lacking QUIC support automatically negotiate HTTP/2 via TCP TLS 1.3/1.2.
- **Alt-Svc Protocol Header**: Automatic injection of `Alt-Svc: h3=":443"; ma=86400` header to inform browsers of HTTP/3 availability.
- **ACME Auto-Encryption (Let's Encrypt)**: Dynamic module `ngx_http_acme_module` built inside multi-stage Docker container, handling certificate issuance and renewals autonomously without certbot or external cron jobs. ACME state persisted via Docker named volume (`acme_state`).
- **Dynamic/Static Gzip Compression**: Optimized at level 5 with `gzip_min_length 1024;` to avoid CPU overhead on payloads under 1KB. Covers 33 MIME types including JS, CSS, JSON, SVG, fonts, and more.
- **Open File Cache (`open_file_cache`)**: Caches up to 10,000 file descriptors, modification times, and sizes in memory with 30s inactivity and 60s validation, eliminating disk `stat()` system calls.
- **TTFB Optimization (Time-To-First-Byte)**: `ssl_buffer_size 4k;` sends smaller TLS frames to accelerate initial browser rendering.
- **TLS 1.2 + TLS 1.3 Only**: Restricts protocols to TLSv1.2 (for HTTP/2 fallback) and TLSv1.3 (for HTTP/3 QUIC), disabling older insecure versions.
- **SSL Session Cache & Timeouts**: Shared SSL session cache (10MB) with 1-day timeout and session tickets disabled for forward secrecy.
- **Diagnostic Response Headers**: Injects `Alt-Svc` (HTTP/3 advertisement), `QUIC-Status`, `X-Protocol`, `X-SSL-Protocol`, and `X-SSL-Cipher` headers on every response. CORS-exposed via `Access-Control-Expose-Headers`.
- **Health Check Endpoint**: Route `/frontHealth` returns `200 OK` with minimal overhead — used by Docker healthcheck and external monitoring.
- **SPA Fallback**: `try_files $uri $uri/ /index.html` enables single-page application routing without additional config.
- **Static Assets Immutable Caching**: JS, CSS, images, and fonts served with `Cache-Control: public, immutable; expires max` and `access_log off`.
- **Built-in HTTP/3 Inspector Dashboard**: The `index.html` page provides a real-time dashboard showing protocol, TTFB, TLS version, cipher, Alt-Svc, and performance breakdown via Navigation Timing API, with a 5-sample TTFB benchmark button.

---

## 🛠️ Usage Instructions

### Step 1: Configure Environment Variables

Create or edit the `.env` file in the project root specifying your domain and contact email for SSL issuance:

```env
DOMAIN=yourdomain.com
DOMAIN_API=api.yourdomain.com
LETSENCRYPT_EMAIL=your-email@domain.com
```

---

### Step 2: Run Host Optimization Script (Ubuntu)

Run the network and firewall optimization script with root privileges:

```bash
sudo ./setup-host.sh
```

---

### Step 3: Start Nginx via Docker Compose

Start the container stack in background:

```bash
docker compose up -d --build
```

**Container details:**
- **Healthcheck**: Docker checks `/frontHealth` every 10s (3s timeout, 5 retries, 10s start period) and auto-restarts on failure.
- **Resource limits**: 128MB memory cap, 100,000 file descriptor ulimits (soft/hard).
- **ACME state**: Persisted across restarts via Docker named volume `acme_state`.
- **DNS resolution**: Configured in Nginx via `resolver 1.1.1.1 8.8.8.8 127.0.0.11` with 5s timeout.
- **Extra hosts**: `host.docker.internal:host-gateway` for host networking access.

---

### Step 4: Validate and Diagnose Server Setup

To verify that all server-side optimizations are active and operating correctly, run on the host:

```bash
./check-host.sh
```

---

## 🧪 Client-Side Validation (Local Machine)

You can run the client diagnostic script on your local machine to verify reachability, HTTP redirect, TLS 1.3, `Alt-Svc` headers, TTFB latency, and UDP 443 HTTP/3 connectivity:

```bash
./check-client.sh yourdomain.com
```

---

## 🌐 How to Enable and Inspect HTTP/3 (`h3`) in Browser DevTools

To inspect the **`h3` (HTTP/3 QUIC)** protocol column in Google Chrome, Microsoft Edge, or Mozilla Firefox:

1. Navigate to your site in the browser (e.g. `https://yourdomain.com/`).
2. Press **F12** (or right-click and select *Inspect*) to open Developer Tools.
3. Select the **Network** tab.
4. Right-click any table column header (e.g., *Name*, *Status*) and check **Protocol**.
5. On initial load, the column will display **`h2`** (HTTP/2) as the browser discovers HTTP/3 via the `Alt-Svc: h3=":443"; ma=86400` header.
6. Press **F5 (Reload)**: The browser will automatically switch to **`h3`** in the protocol column.

---

## 🚨 Troubleshooting & Common Errors

If client diagnostic scripts or browser checks report issues, refer to the common causes and solutions below:

### 1. ⚠️ Protocol column remains `h2` and does not switch to `h3`
- **Most Common Cause**: **Oracle Cloud (OCI)** network firewall blocks **UDP traffic on port 443** by default in Security Lists.
- **Solution**:
  1. Access the **Oracle Cloud Console** (`cloud.oracle.com`).
  2. Navigate to **Networking** → **Virtual Cloud Networks (VCNs)** → select your VCN.
  3. Click **Security Lists** → select the default Security List.
  4. Under **Ingress Rules**, click **Add Ingress Rules**:
     - **Source CIDR**: `0.0.0.0/0`
     - **IP Protocol**: `UDP`
     - **Destination Port Range**: `443`
     - **Description**: `HTTP/3 QUIC UDP`

### 2. ❌ DNS Resolution Failure (`Could not resolve hostname`)
- **Solution**: Verify that your DDNS or DNS provider (No-IP, DuckDNS, Cloudflare) is updated with your instance's current public IP address.

### 3. ❌ Connection Refused or Timeout on Ports 80 / 443
- **Solution**: Ensure the Nginx container is running (`docker compose up -d`) and execute `sudo ./setup-host.sh` on the host to open ports in UFW/IPTables.

### 4. ❌ Invalid or Missing SSL Certificate
- **Solution**: Wait 1 to 2 minutes after container startup for the ACME module to complete the HTTP-01 Let's Encrypt challenge. Monitor container logs with `docker logs sisaba.nginx`.

---

## 📦 Alternatives: Using Pre-built Image

To save time and computational resources on smaller production servers, build the container image on your development machine (or via GitHub Actions / CI/CD) and push/transfer the pre-built image.

### Option A: Via Docker Hub / Registry (Recommended)

1. **Build and push image from a fast machine**:
   ```bash
   docker build -t your-username/nginx-edge-acme:latest ./nginx
   docker push your-username/nginx-edge-acme:latest
   ```

2. **In the production `docker-compose.yml` file**, replace the `build:` directive with `image:`:
   ```yaml
   services:
     nginx:
       image: your-username/nginx-edge-acme:latest
       container_name: sisaba.nginx
       network_mode: "host"
       ...
   ```

3. **On the production server, start without building**:
   ```bash
   docker compose up -d
   ```

---

### Option B: Direct File Transfer (`docker save` / `docker load`)

1. **Build and archive image (.tar.gz) on local machine**:
   ```bash
   docker build -t sisaba.nginx ./nginx
   docker save sisaba.nginx | gzip > nginx-acme-image.tar.gz
   ```

2. **Transfer archived image to production server via SCP**:
   ```bash
   scp nginx-acme-image.tar.gz user@your-server-ip:/tmp/
   ```

3. **On production server, load the pre-built image**:
   ```bash
   docker load < /tmp/nginx-acme-image.tar.gz
   docker compose up -d
   ```

---

## 🔄 Exposing a Backend App Through This Nginx (Reverse Proxy — repoaulas "Opção B")

This stack can act as the **host proxy** for external applications. A common case is the
[`repoaulas`](repoaulas/) platform deployed with its **Opção B** (no Nginx inside the app
container): the Nginx here terminates TLS/QUIC on `:443` and reverse-proxies to the app
backend on a loopback port.

### Architecture

- `DOMAIN` (`uzedasolucoes.com.br`): serves the static dashboard from `./files` (HTTP/3 + ACME).
- `aulas.${DOMAIN}` (`aulas.uzedasolucoes.com.br`): the `server_name aulas.${DOMAIN}` block in
  [`nginx.conf.template`](nginx.conf.template) reverse-proxies **all** requests to
  `http://127.0.0.1:8080` (the app's `bun-server`).

> Both domains receive their **own** Let's Encrypt certificate automatically — the ACME module
> issues one per `server_name`. The HTTP server block on port 80 includes `aulas.${DOMAIN}`
> so the HTTP-01 challenge and the HTTP→HTTPS redirect work for the subdomain too. The second
> server block declares `listen 443 quic;` (without `reuseport`) so it shares the QUIC UDP
> socket with the main domain and routes by SNI.

### Deploying repoaulas (Opção B)

1. **Configure `repoaulas/.env` for Opção B** (backend binds only to host loopback):
   ```env
   SERVER_NAME=aulas.uzedasolucoes.com.br
   PORT=8080
   BIND_ADDRESS=127.0.0.1
   CORS_ORIGIN=https://aulas.uzedasolucoes.com.br
   ```

2. **Build the frontend and start only the bun-server** (no profile → no container Nginx):
   ```bash
   cd repoaulas/frontend && npm run build        # gera ./frontend/dist (montado no container)
   cd repoaulas && docker compose -f docker-compose.prod.yml up -d
   ```

3. **The `aulas.${DOMAIN}` proxy block forwards:**
   - `/api/` → `http://127.0.0.1:8080/` (prefix stripped — the Bun routes are registered without `/api`);
   - everything else (`/`, `/materias/`, `/disciplinas/`, `/cursos`) → `http://127.0.0.1:8080`.
   > `/materias`, `/disciplinas` and `/cursos` **MUST always be proxied**, never served from disk:
   > the Bun backend enforces the course password and emits the CSP for the Marp-generated HTML.

4. **Restart the Nginx container** to re-render the template and issue the subdomain certificate:
   ```bash
   docker compose restart nginx        # re-executa o entrypoint (envsubst) e re-gera conf.d
   # ou, para reconstruir do zero:
   docker compose up -d --force-recreate nginx
   ```

5. **Validate:**
   ```bash
   curl -I https://aulas.uzedasolucoes.com.br          # 200, Alt-Svc h3
   curl https://aulas.uzedasolucoes.com.br/api/cursos  # JSON da API (proxy)
   ```

> **Note:** the proxy target (`127.0.0.1:8080`) is currently hardcoded in `nginx.conf.template`.
> Keep the backend published on the same loopback port, or edit the two `proxy_pass` lines.

---

## 🔍 How to Test HTTP/3 and Fallback

### 1. Test using cURL (with HTTP/3 support):
```bash
curl -I --http3 https://yourdomain.com
```

### 2. Verify Alt-Svc advertisement header:
```bash
curl -sI https://yourdomain.com | grep -i alt-svc
```

---

## 🔐 License & Maintenance
Designed for high-performance environments running Nginx 1.26+, OpenSSL 3.0+, and Ubuntu 20.04/22.04/24.04 LTS.
