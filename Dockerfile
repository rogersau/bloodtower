# syntax=docker/dockerfile:1.7

# Multi-stage Dockerfile for BloodTower (minimal FROM scratch runtime image).
#   docker build -t bloodtower:local .

# ---------------------------------------------------------------------------
# Stage 1: Builder Toolchain (Ubuntu 24.04 + pinned Blood toolchain)
# ---------------------------------------------------------------------------
FROM ubuntu:24.04 AS toolchain

ARG DEBIAN_FRONTEND=noninteractive
ARG BLOOD_VERSION=0.0.30

RUN apt-get update && apt-get install -y --no-install-recommends \
        busybox-static \
        ca-certificates \
        clang \
        curl \
        git \
        lld \
        tzdata \
    && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL https://blood-lang.org/install.sh | sh -s -- --version "${BLOOD_VERSION}" \
    && /root/.blood/bin/blood --version

ENV PATH="/root/.blood/bin:${PATH}"

WORKDIR /src

COPY workspace.blood package.lock ./
COPY packages/ ./packages/

RUN mkdir -p /out && blood pkg fetch

# ---------------------------------------------------------------------------
# Stage 2: Build release binary & assemble minimal scratch rootfs
# ---------------------------------------------------------------------------
FROM toolchain AS build-bloodtower

RUN blood build --frozen --release -o /out/bloodtower bloodtower.main

RUN set -eu; \
    mkdir -p /rootfs/usr/local/bin /rootfs/bin /rootfs/etc/ssl/certs \
             /rootfs/usr/share/zoneinfo /rootfs/data /rootfs/tmp; \
    cp /out/bloodtower /rootfs/usr/local/bin/bloodtower; \
    chmod 0755 /rootfs/usr/local/bin/bloodtower; \
    ldd /out/bloodtower | awk '{for(i=1;i<=NF;i++) if($i ~ /^\//) print $i}' | sort -u | while read -r lib; do \
        mkdir -p "/rootfs$(dirname "$lib")"; \
        cp -L "$lib" "/rootfs$lib"; \
    done; \
    cp /etc/ssl/certs/ca-certificates.crt /rootfs/etc/ssl/certs/ca-certificates.crt; \
    cp -r /usr/share/zoneinfo/. /rootfs/usr/share/zoneinfo/; \
    printf 'root:x:0:0:root:/root:/bin/sh\n' > /rootfs/etc/passwd; \
    printf 'root:x:0:\n' > /rootfs/etc/group; \
    printf 'hosts: files dns\n' > /rootfs/etc/nsswitch.conf; \
    cp /bin/busybox /rootfs/bin/busybox; \
    chmod 0755 /rootfs/bin/busybox; \
    for cmd in sh wget; do ln -s /bin/busybox "/rootfs/bin/$cmd"; done; \
    chmod 1777 /rootfs/tmp

# ---------------------------------------------------------------------------
# Stage 3: Minimal scratch runtime image
# ---------------------------------------------------------------------------
FROM scratch AS bloodtower

LABEL org.opencontainers.image.title="BloodTower"
LABEL org.opencontainers.image.description="Drop-in Watchtower replacement in pure Blood: scheduled Docker updates, health checks, automatic rollback and auto-heal."
LABEL org.opencontainers.image.url="https://github.com/rogersau/bloodtower"
LABEL org.opencontainers.image.source="https://github.com/rogersau/bloodtower"
LABEL org.opencontainers.image.licenses="MIT"

COPY --from=build-bloodtower /rootfs /

ENV PATH="/usr/local/bin:/bin"
ENV SSL_CERT_FILE="/etc/ssl/certs/ca-certificates.crt"
ENV TZ="UTC"

WORKDIR /data

EXPOSE 8080/tcp

HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
    CMD ["/bin/wget", "-qO-", "http://127.0.0.1:8080/health"]

ENTRYPOINT ["/usr/local/bin/bloodtower"]
CMD ["--port", "8080", "--db", "/data/bloodtower.db"]
