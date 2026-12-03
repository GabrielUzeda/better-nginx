# 🚀 Nginx Edge Optimization Stack (HTTP/3 QUIC, kTLS Zero-Copy, BBR & Auto-SSL)

Uma infraestrutura de alta performance para Nginx em Docker contendo **HTTP/3 (QUIC)** com fallback transparente para **HTTP/2 e HTTP/1.1**, **Kernel TLS (kTLS) Zero-Copy**, otimização de congestionamento **TCP BBR**, ajuste de janela inicial **initcwnd 30**, compressão **Gzip**, cache de descritores de arquivos em memória e **auto-encriptação TLS com renovação automática via ACME (Let's Encrypt)**.

---

## 📋 Requisitos do Sistema

- **Sistema Operacional**: Ubuntu 20.04 LTS, 22.04 LTS ou 24.04 LTS (ou Linux com Kernel 4.19+ para suporte a kTLS e BBR).
- **Software**:
  - Docker `v20.10+`
  - Docker Compose `v2.0+`
  - Pacotes `curl` e `gettext-base` (`envsubst`)
- **Hardware Recomendado**:
  - **Para compilação local**: Mínimo 1 vCPU / 1GB RAM (Recomendado: 2+ vCPUs e 2GB+ RAM).
  - **Usando imagem pré-compilada**: Mínimo 1 vCPU / 512MB RAM.

> [!WARNING]
> ### ⏳ Aviso sobre o Tempo de Compilação Inicial
> A primeira execução do comando `docker compose up -d --build` realiza a compilação do módulo dinâmico ACME (`ngx_http_acme_module`) utilizando **Rust/Cargo** e **GCC/Alpine-SDK** em um estágio multi-stage do Docker.
> - Em máquinas com **poucos recursos**, como instâncias micro (ex: **Oracle Cloud `VM.Standard.E2.1.Micro`** com 1 vCPU / 1GB RAM), o tempo total de compilação pode chegar a **1917.1s (~32 minutos)**.
> - Se você deseja **evitar a compilação no servidor de produção**, consulte a seção **"Alternativas: Usando Imagem Pré-compilada"** abaixo para utilizar imagens geradas previamente ou em CI/CD.

---

## 💡 Recursos e Otimizações Implementadas

### ⚡ 1. Camada de Transporte e Kernel (Host Ubuntu)
- **Zero-Copy Kernel TLS (kTLS)**: A criptografia TLS é delegada diretamente ao Kernel do Linux via OpenSSL (`ssl_conf_command Options KTLS`), eliminando cópias repetitivas de buffer entre o espaço de usuário e o Kernel durante transmissões `sendfile`.
- **TCP BBR + FQ**: Habilita o algoritmo de controle de congestionamento **BBR (Bottleneck Bandwidth and RTT)** do Google com *Fair Queueing* (`qdisc=fq`), otimizando o throughput e reduzindo o bufferbloat.
- **Janela Inicial de 30 Pacotes (`initcwnd 30` & `initrwnd 30`)**: Aumenta a janela inicial de recepção/envio na rota padrão do sistema, permitindo que conexões TLS e ativos iniciais sejam entregues na primeira rodada de RTT.
- **Fila de Sockets de Alta Concorrência**: Ampliação das filas do Kernel via `sysctl.conf` (`net.core.somaxconn=65535`, `net.ipv4.tcp_max_syn_backlog=65535`, `net.ipv4.ip_local_port_range=1024 65535`, `net.ipv4.tcp_tw_reuse=1`) para evitar recusas de conexão sob picos extremos de tráfego.
- **Auto-Configuração e Persistência de Firewall**:
  - Detecta e libera automaticamente as portas **80/tcp (HTTP)**, **443/tcp (HTTPS)** e **443/udp (HTTP/3 QUIC)** no **UFW**, **IPTables** e **Firewalld**.
  - Persistência 100% garantida via serviço Systemd dedicado (`network-optimization.service`), `/etc/modules` e `/etc/sysctl.conf`.

### 🌐 2. Camada de Aplicação e Tuning de Concorrência (Nginx)
- **HTTP/3 (QUIC via UDP)**: Suporte nativo à terceira geração do protocolo HTTP via porta `443/udp` com `reuseport`, `quic_gso` (segmentação UDP em lote: menos `sendmsg`; o kernel segmenta em software, a menos que a NIC exponha `tx-udp-segmentation`) e `quic_retry` (proteção anti-amplificação UDP).
- **Otimização de Workers e Concorrência Epoll**: Configuração de `worker_processes auto;`, `worker_rlimit_nofile 100000;`, `worker_connections 10000;`, `multi_accept off;` e `ulimits: nofile: 100000` no Docker para maximizar vazão de CPU e evitar esgotamento de descritores de arquivo.
- **Aviso sobre Trade-offs do `multi_accept`**:
  - O `multi_accept` é mantido **`off` por padrão** para minimizar a latência TTFB (reduzindo o tempo de resposta de ~15ms para ~0.6-2ms).
  - *Como funciona*: Quando `multi_accept` está `on`, uma única thread worker do Nginx tenta aceitar *todas* as conexões pendentes na fila do Kernel em um loop bloqueante. Sob carga ou em servidores com Poucas vCPUs, essa thread única fica travada enquanto outros núcleos de CPU ficam ociosos. Manter `multi_accept off` permite que o Kernel do Linux distribua o aceite de conexões de forma homogênea entre todos os núcleos de CPU workers.
- **Reciclagem de Sockets e Timeouts Agressivos**:
  - `reset_timedout_connection on;`: Envia pacotes TCP RST para liberar memória RAM de sockets expirados instantaneamente.
  - `keepalive_requests 10000;` & `keepalive_timeout 30s;`: Maximiza reutilização de conexões sem acumular conexões zumbis.
  - `client_body_timeout 10s;`, `client_header_timeout 10s;` & `send_timeout 5s;`: Libera workers travados por clientes lentos.
- **Proteção contra Sobrecarga e Mitigação DDoS**:
  - `limit_conn_zone` / `limit_conn conn_limit_per_ip 50;`: Limita conexões simultâneas por IP.
  - `limit_req_zone` / `limit_req zone=req_limit_per_ip burst=40 nodelay;`: Protege rotas da aplicação com taxa de 20r/s + buffer de burst.
- **Ocultação de Fingerprint / Segurança**: `server_tokens off;` oculta a versão do Nginx nos cabeçalhos e páginas de erro.
- **Fallback Transparente HTTP/2 & HTTP/1.1**: Clientes que não suportam QUIC negociam automaticamente HTTP/2 via TCP TLS 1.3/1.2.
- **Anúncio de Protocolo Alt-Svc**: Injeção automática do cabeçalho `Alt-Svc: h3=":443"; ma=86400` para notificar navegadores sobre a disponibilidade do HTTP/3.
- **Auto-Encriptação ACME (Let's Encrypt)**: Módulo dinâmico `ngx_http_acme_module` compilado em multi-stage build no Docker, emitindo e renovando certificados TLS de forma 100% autônoma sem necessidade de certbot ou cronjobs externos. Estado ACME persistido via volume nomeado Docker (`acme_state`).
- **Compressão Gzip Dynamic/Static**: Compressão otimizada com `gzip_min_length 1024;` para evitar sobrecarga de CPU em arquivos menores que 1KB. Cobre 33 tipos MIME incluindo JS, CSS, JSON, SVG, fontes e mais.
- **Open File Cache (`open_file_cache`)**: Cacheia até 10.000 descritores de arquivo, datas de modificação e tamanhos em memória com 30s de inatividade e validação a cada 60s, eliminando chamadas `stat()` ao disco.
- **Otimização de TTFB (Time-To-First-Byte)**: `ssl_buffer_size 4k;` para enviar frames TLS menores e acelerar a renderização inicial no navegador.
- **Apenas TLS 1.2 + TLS 1.3**: Restringe protocolos a TLSv1.2 (fallback HTTP/2) e TLSv1.3 (HTTP/3 QUIC), desabilitando versões inseguras antigas.
- **Cache SSL Session & Timeouts**: Cache compartilhado de sessão SSL (10MB) com timeout de 1 dia e session tickets desabilitados para forward secrecy.
- **Cabeçalhos de Diagnóstico**: Injeta `Alt-Svc` (anúncio HTTP/3), `QUIC-Status`, `X-Protocol`, `X-SSL-Protocol` e `X-SSL-Cipher` em toda resposta. Expostos via CORS `Access-Control-Expose-Headers`.
- **Endpoint de Health Check**: Rota `/frontHealth` retorna `200 OK` com sobrecarga mínima — usada pelo healthcheck do Docker e monitoramento externo.
- **SPA Fallback**: `try_files $uri $uri/ /index.html` permite roteamento de single-page applications sem configuração adicional.
- **Cache Imutável de Ativos Estáticos**: JS, CSS, imagens e fontes servidos com `Cache-Control: public, immutable; expires max` e `access_log off`.
- **Painel HTTP/3 Inspector Integrado**: A página `index.html` oferece um painel em tempo real exibindo protocolo, TTFB, versão TLS, cifra, Alt-Svc e desempenho via Navigation Timing API, com botão de benchmark TTFB (5 amostras).

---

## 🛠️ Instruções de Uso

### Passo 1: Configurar Variáveis de Ambiente

Crie ou edite o arquivo `.env` na raiz do projeto especificando seu domínio e e-mail para a emissão dos certificados SSL:

```env
DOMAIN=seusite.com.br
DOMAIN_API=api.seusite.com.br
LETSENCRYPT_EMAIL=seu-email@dominio.com.br
```

---

### Passo 2: Executar a Otimização do Hospedeiro (Ubuntu)

Execute o script de otimização de rede e firewall com privilégios root:

```bash
sudo ./setup-host.sh
```

---

### Passo 3: Iniciar o Nginx via Docker Compose

Inicie a pilha de containers em segundo plano:

```bash
docker compose up -d --build
```

**Detalhes do container:**
- **Healthcheck**: Docker verifica `/frontHealth` a cada 10s (3s timeout, 5 tentativas, 10s start period) e reinicia automaticamente em caso de falha.
- **Limites de recursos**: 128MB de memória, 100.000 ulimits de descritores de arquivo (soft/hard).
- **Estado ACME**: Persistido entre reinicializações via volume nomeado Docker `acme_state`.
- **Resolução DNS**: Configurada no Nginx via `resolver 1.1.1.1 8.8.8.8 127.0.0.11` com timeout de 5s.
- **Extra hosts**: `host.docker.internal:host-gateway` para acesso à rede do host.

---

### Passo 4: Validar e Diagnosticar o Setup no Servidor

Para verificar se todas as otimizações do servidor estão ativas e funcionando perfeitamente, execute no hospedeiro:

```bash
./check-host.sh
```

---

## 🧪 Validação no Lado do Cliente (Máquina Local)

Você pode executar o script de diagnóstico do cliente em sua máquina local para verificar o desempenho, redirecionamento HTTP, suporte a TLS 1.3, cabeçalhos `Alt-Svc` e conectividade com a porta 443 UDP (HTTP/3):

```bash
./check-client.sh seusite.com.br
```

---

## 🌐 Como Habilitar e Visualizar o HTTP/3 (`h3`) no Navegador (F12)

Para verificar a coluna de protocolo **`h3` (HTTP/3 QUIC)** nas Ferramentas do Desenvolvedor do Google Chrome, Microsoft Edge ou Mozilla Firefox:

1. Acesse o seu site no navegador (ex: `https://seusite.com.br/`).
2. Pressione **F12** (ou clique com o botão direito e selecione *Inspecionar*) para abrir o DevTools.
3. Selecione a aba **Rede (Network)**.
4. Clique com o botão direito do mouse sobre qualquer cabeçalho de coluna da tabela (ex: *Nome*, *Status*) e marque a opção **Protocolo (Protocol)**.
5. Na primeira visita, a coluna mostrará **`h2`** (HTTP/2) pois o navegador descobre a disponibilidade do HTTP/3 via cabeçalho `Alt-Svc: h3=":443"; ma=86400`.
6. Pressione **F5 (Recarregar)**: O navegador alternará automaticamente para **`h3`** na coluna de protocolo.

---

## 🚨 Solução de Problemas e Erros Comuns

Se a validação no cliente ou no navegador indicar falhas, consulte as causas e soluções mais comuns:

### 1. ⚠️ A coluna de protocolo permanece em `h2` e não alterna para `h3`
- **Causa Mais Comum**: O firewall de rede da **Oracle Cloud (OCI)** bloqueia o tráfego **UDP na porta 443** por padrão nas *Security Lists*.
- **Solução**:
  1. Acesse o **Console da Oracle Cloud** (`cloud.oracle.com`).
  2. Vá em **Networking** → **Virtual Cloud Networks (VCNs)** → selecione sua VCN.
  3. Clique em **Security Lists** → selecione a lista de segurança padrão.
  4. Em **Ingress Rules**, adicione a seguinte regra:
     - **Source CIDR**: `0.0.0.0/0`
     - **IP Protocol**: `UDP`
     - **Destination Port Range**: `443`
     - **Description**: `HTTP/3 QUIC UDP`

### 2. ❌ Falha na Resolução DNS (`Could not resolve hostname`)
- **Solução**: Verifique se o seu serviço de DNS (No-IP, DuckDNS, Cloudflare) atualizou corretamente o IP público da instância.

### 3. ❌ Conexão Recusada ou Timeout nas Portas 80 / 443
- **Solução**: Certifique-se de que o container do Nginx está rodando (`docker compose up -d`) e execute `sudo ./setup-host.sh` no hospedeiro para liberar as portas no UFW/IPTables.

### 4. ❌ Certificado SSL Inválido ou Não Emitido
- **Solução**: Aguarde de 1 a 2 minutos após o início do container para que o módulo ACME finalize o desafio HTTP-01 com o Let's Encrypt. Acompanhe os logs via `docker logs sisaba.nginx`.

---

## 📦 Alternativas: Usando Imagem Pré-compilada

Para economizar tempo e recursos em servidores de produção menores, compile a imagem em sua máquina de desenvolvimento (ou no GitHub Actions / CI/CD) e envie a imagem pronta.

### Opção A: Via Docker Hub / Registry (Recomendado)

1. **Compilar e enviar a imagem a partir de uma máquina rápida**:
   ```bash
   docker build -t seu-usuario/nginx-edge-acme:latest ./nginx
   docker push seu-usuario/nginx-edge-acme:latest
   ```

2. **No arquivo `docker-compose.yml` do servidor de produção**, troque o bloco `build:` pela propriedade `image:`:
   ```yaml
   services:
     nginx:
       image: seu-usuario/nginx-edge-acme:latest
       container_name: sisaba.nginx
       network_mode: "host"
       ...
   ```

3. **No servidor de produção, inicie sem precisar compilar**:
   ```bash
   docker compose up -d
   ```

---

### Opção B: Via Transferência Direta (`docker save` / `docker load`)

1. **Compilar e salvar o arquivo da imagem (.tar.gz) na máquina local**:
   ```bash
   docker build -t sisaba.nginx ./nginx
   docker save sisaba.nginx | gzip > nginx-acme-image.tar.gz
   ```

2. **Enviar o arquivo compilado para o servidor de produção via SCP**:
   ```bash
   scp nginx-acme-image.tar.gz usuario@seu-servidor-ip:/tmp/
   ```

3. **No servidor de produção, carregar a imagem pronta**:
   ```bash
   docker load < /tmp/nginx-acme-image.tar.gz
   docker compose up -d
   ```

---

## 🔍 Como Testar o HTTP/3 e Fallback

### 1. Testando via cURL (com suporte a HTTP/3):
```bash
curl -I --http3 https://seusite.com.br
```

### 2. Verificando o cabeçalho de anúncio Alt-Svc:
```bash
curl -sI https://seusite.com.br | grep -i alt-svc
```

---

## 🔐 Licença e Manutenção
Projetado para ambientes de altíssimo desempenho com Nginx 1.26+, OpenSSL 3.0+ e Ubuntu 20.04/22.04/24.04 LTS.
