# Stage 1: Build the nginx-acme dynamic module
FROM nginx:stable-alpine AS builder

# Install build dependencies
RUN apk add --no-cache \
    alpine-sdk \
    bash \
    findutils \
    gcc \
    libc-dev \
    make \
    openssl-dev \
    pcre2-dev \
    zlib-dev \
    linux-headers \
    curl \
    clang \
    clang-dev \
    git \
    rust \
    cargo \
    pkgconf

ENV LIBCLANG_PATH=/usr/lib

# Fetch the exact source code for the NGINX version inside the stable-alpine image
WORKDIR /usr/src
RUN NGINX_VERSION=$(nginx -v 2>&1 | sed 's/^.*nginx\///') && \
    wget https://nginx.org/download/nginx-$NGINX_VERSION.tar.gz && \
    tar -zxf nginx-$NGINX_VERSION.tar.gz && \
    mv nginx-$NGINX_VERSION nginx

WORKDIR /usr/src/nginx

# Clone the nginx-acme module repository
# We use the latest master branch for best compatibility
RUN git clone https://github.com/nginx/nginx-acme.git /usr/src/nginx-acme

# Configure and compile NGINX with the dynamic module
# We pass the same OpenSSL args but rely on system-provided libraries
RUN ./configure --with-compat --with-http_ssl_module --add-dynamic-module=/usr/src/nginx-acme && \
    make modules

# Stage 2: Create the runtime image with the compiled module
FROM nginx:stable-alpine

# Install additional requirements if necessary (e.g., ca-certificates are usually present)
RUN apk add --no-cache ca-certificates

# Copy the compiled `ngx_http_acme_module.so` from the builder stage
# Nginx modules go to /usr/lib/nginx/modules by convention in official alpine image
COPY --from=builder /usr/src/nginx/objs/ngx_http_acme_module.so /usr/lib/nginx/modules/

# Copy tuned main nginx.conf (includes load_module, worker_rlimit_nofile, and epoll events)
COPY nginx.conf /etc/nginx/nginx.conf

# Copy the envsubst script to the entrypoint directory
COPY envsubst.sh /docker-entrypoint.d/20-envsubst-on-templates.sh
RUN chmod +x /docker-entrypoint.d/20-envsubst-on-templates.sh