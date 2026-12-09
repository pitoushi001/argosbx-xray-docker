# 复用官方镜像内的可执行文件，避免从 GitHub Releases 直接下载
# 可通过 --build-arg 固定版本，例如：
#   docker build --build-arg XRAY_IMAGE=ghcr.io/xtls/xray-core:<版本> \
#                --build-arg CLOUDFLARED_IMAGE=cloudflare/cloudflared:2026.12.0 .
ARG XRAY_IMAGE=ghcr.io/xtls/xray-core:latest
ARG CLOUDFLARED_IMAGE=cloudflare/cloudflared:latest

FROM ${XRAY_IMAGE} AS xray
FROM ${CLOUDFLARED_IMAGE} AS cloudflared

FROM alpine:3.20

RUN apk add --no-cache ca-certificates tzdata \
    && rm -rf /var/cache/apk/*

COPY --from=xray /usr/local/bin/xray /usr/local/bin/xray
COPY --from=cloudflared /usr/local/bin/cloudflared /usr/local/bin/cloudflared

RUN xray version && cloudflared --version

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

# UUID、VLESS Encryption 密钥与配置持久化目录
VOLUME ["/data"]

# 默认 Vless-ws-enc 端口（可通过 VLESS_PORT 覆盖）
EXPOSE 10000

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
