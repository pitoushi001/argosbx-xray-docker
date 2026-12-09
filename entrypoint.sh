#!/bin/sh
set -eu

# ============================================================
# Xray Vless-ws-enc + Cloudflare 固定隧道（Argo）单协议镜像
#
# 环境变量：
#   VLESS_PORT            Vless-ws-enc 本地监听端口，默认 10000
#   CF_DOMAIN             Cloudflare 固定隧道公网域名（必填）
#   CF_TOKEN              Cloudflare 固定隧道 Token（必填）
#   UUID                  客户端 UUID，可选；留空自动生成并持久化
#   WS_PATH               WebSocket 路径，可选；默认 /<UUID>-vw
#   CDN_ADDRESS           客户端连接的 CDN 地址/优选 IP，默认 CF_DOMAIN
#   CDN_PORT              客户端 TLS 端口，默认 443
#   VLESS_ENCRYPTION_KEY  客户端 encryption 值，可选
#   VLESS_DECRYPTION_KEY  服务端 decryption 值，可选
#   XRAY_ONLY             设为 1 时只启动 Xray，不启动隧道（调试用）
#   TZ                    时区，由容器 TZ 环境变量控制
# ============================================================

DATA_DIR="${DATA_DIR:-/data}"
mkdir -p "$DATA_DIR"

VLESS_PORT="${VLESS_PORT:-10000}"
CF_DOMAIN="${CF_DOMAIN:-}"
CF_TOKEN="${CF_TOKEN:-}"
UUID="${UUID:-}"
WS_PATH="${WS_PATH:-}"
CDN_ADDRESS="${CDN_ADDRESS:-}"
CDN_PORT="${CDN_PORT:-443}"
VLESS_ENCRYPTION_KEY="${VLESS_ENCRYPTION_KEY:-}"
VLESS_DECRYPTION_KEY="${VLESS_DECRYPTION_KEY:-}"
XRAY_ONLY="${XRAY_ONLY:-0}"

log() {
    echo "[argosbx-xray] $*"
}

die() {
    echo "[argosbx-xray][ERROR] $*" >&2
    exit 1
}

if [ "$XRAY_ONLY" != "1" ]; then
    [ -n "$CF_TOKEN" ] || die "缺少环境变量 CF_TOKEN（Cloudflare 固定隧道 Token）"
fi
[ -n "$CF_DOMAIN" ] || die "缺少环境变量 CF_DOMAIN（Cloudflare 固定隧道公网域名）"

# 容错：允许粘贴带协议头或结尾斜杠的域名
CF_DOMAIN="${CF_DOMAIN#http://}"
CF_DOMAIN="${CF_DOMAIN#https://}"
CF_DOMAIN="${CF_DOMAIN%%/*}"
[ -n "$CF_DOMAIN" ] || die "CF_DOMAIN 不能为空"

case "$VLESS_PORT" in
    ''|*[!0-9]*) die "VLESS_PORT 必须是数字，当前值：$VLESS_PORT" ;;
esac
if [ "$VLESS_PORT" -lt 1 ] || [ "$VLESS_PORT" -gt 65535 ]; then
    die "VLESS_PORT 必须在 1-65535 之间，当前值：$VLESS_PORT"
fi

case "$CDN_PORT" in
    ''|*[!0-9]*) die "CDN_PORT 必须是数字，当前值：$CDN_PORT" ;;
esac
if [ "$CDN_PORT" -lt 1 ] || [ "$CDN_PORT" -gt 65535 ]; then
    die "CDN_PORT 必须在 1-65535 之间，当前值：$CDN_PORT"
fi

CDN_ADDRESS="${CDN_ADDRESS:-$CF_DOMAIN}"

# ---------- UUID：优先环境变量，其次复用 /data 中的历史值，最后自动生成 ----------
if [ -n "$UUID" ]; then
    echo "$UUID" > "$DATA_DIR/uuid"
elif [ -s "$DATA_DIR/uuid" ]; then
    UUID="$(cat "$DATA_DIR/uuid")"
else
    UUID="$(xray uuid)"
    echo "$UUID" > "$DATA_DIR/uuid"
fi

# ---------- WebSocket 路径 ----------
WS_PATH="${WS_PATH:-/${UUID}-vw}"
case "$WS_PATH" in
    /*) ;;
    *) WS_PATH="/$WS_PATH" ;;
esac

# ---------- VLESS Encryption 密钥对 ----------
# 服务端使用 decryption，客户端使用 encryption，两者必须配对。
if [ -n "$VLESS_ENCRYPTION_KEY" ] || [ -n "$VLESS_DECRYPTION_KEY" ]; then
    [ -n "$VLESS_ENCRYPTION_KEY" ] && [ -n "$VLESS_DECRYPTION_KEY" ] \
        || die "VLESS_ENCRYPTION_KEY 与 VLESS_DECRYPTION_KEY 必须同时提供"
    printf '%s\n' "$VLESS_DECRYPTION_KEY" > "$DATA_DIR/dekey"
    printf '%s\n' "$VLESS_ENCRYPTION_KEY" > "$DATA_DIR/enkey"
elif [ -s "$DATA_DIR/dekey" ] && [ -s "$DATA_DIR/enkey" ]; then
    :
else
    log "生成 VLESS Encryption 密钥对（ML-KEM-768）..."
    KEYS="$(xray vlessenc 2>/dev/null)" || die "xray vlessenc 执行失败"
    VLESS_DECRYPTION_KEY="$(printf '%s\n' "$KEYS" | awk -F'"' '/"decryption":/{v=$4} END{print v}')"
    VLESS_ENCRYPTION_KEY="$(printf '%s\n' "$KEYS" | awk -F'"' '/"encryption":/{v=$4} END{print v}')"
    [ -n "$VLESS_DECRYPTION_KEY" ] && [ -n "$VLESS_ENCRYPTION_KEY" ] \
        || die "无法解析 xray vlessenc 输出"
    printf '%s\n' "$VLESS_DECRYPTION_KEY" > "$DATA_DIR/dekey"
    printf '%s\n' "$VLESS_ENCRYPTION_KEY" > "$DATA_DIR/enkey"
fi
VLESS_DECRYPTION_KEY="$(cat "$DATA_DIR/dekey")"
VLESS_ENCRYPTION_KEY="$(cat "$DATA_DIR/enkey")"

# ---------- 生成 Xray 配置 ----------
CONFIG="$DATA_DIR/config.json"
cat > "$CONFIG" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "tag": "vless-ws",
      "listen": "::",
      "port": ${VLESS_PORT},
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "${UUID}",
            "flow": "xtls-rprx-vision"
          }
        ],
        "decryption": "${VLESS_DECRYPTION_KEY}"
      },
      "streamSettings": {
        "network": "ws",
        "wsSettings": {
          "path": "${WS_PATH}"
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": ["http", "tls", "quic"],
        "metadataOnly": false
      }
    }
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "tag": "direct"
    }
  ]
}
EOF

if ! xray run -test -c "$CONFIG" >/dev/null 2>&1; then
    xray run -test -c "$CONFIG" || true
    die "Xray 配置校验失败"
fi

# ---------- 生成 Vless-ws-enc 分享链接 ----------
# host / sni 固定为隧道域名；add 可使用 CDN 优选地址；客户端端口默认 443
VLESS_LINK_TLS="vless://${UUID}@${CDN_ADDRESS}:${CDN_PORT}?encryption=${VLESS_ENCRYPTION_KEY}&flow=xtls-rprx-vision&type=ws&host=${CF_DOMAIN}&path=${WS_PATH}&security=tls&sni=${CF_DOMAIN}&fp=chrome&insecure=0&allowInsecure=0#vless-ws-enc-argo-tls"
VLESS_LINK_PLAIN="vless://${UUID}@${CDN_ADDRESS}:80?encryption=${VLESS_ENCRYPTION_KEY}&flow=xtls-rprx-vision&type=ws&host=${CF_DOMAIN}&path=${WS_PATH}&security=none#vless-ws-enc-argo"

log "============================================================"
log "Xray Vless-ws-enc + Cloudflare 固定隧道已启动"
log "UUID        : ${UUID}"
log "WS 路径     : ${WS_PATH}"
log "本地端口    : ${VLESS_PORT}"
log "隧道域名    : ${CF_DOMAIN}"
log "CDN 地址    : ${CDN_ADDRESS}"
log "CDN 端口    : ${CDN_PORT}"
log "------------------------------------------------------------"
log "Vless-ws-enc(TLS ${CDN_PORT}) 分享链接："
log "${VLESS_LINK_TLS}"
log "------------------------------------------------------------"
log "Vless-ws-enc(80) 分享链接："
log "${VLESS_LINK_PLAIN}"
log "------------------------------------------------------------"
log "请确保 Cloudflare Zero Trust 隧道中 ${CF_DOMAIN} 的"
log "服务地址指向：http://localhost:${VLESS_PORT}"
log "============================================================"

# ---------- 仅调试模式：只启动 Xray ----------
if [ "$XRAY_ONLY" = "1" ]; then
    log "XRAY_ONLY=1，仅启动 Xray，不启动 Cloudflare 隧道"
    exec xray run -c "$CONFIG"
fi

# ---------- 启动 Xray ----------
xray run -c "$CONFIG" &
XRAY_PID=$!

sleep 2
if ! kill -0 "$XRAY_PID" 2>/dev/null; then
    die "Xray 启动失败，请检查上面的日志"
fi

# ---------- 启动 Cloudflared 固定隧道 ----------
cloudflared tunnel --no-autoupdate --edge-ip-version auto --protocol http2 \
    run --token "$CF_TOKEN" &
CLOUDFLARED_PID=$!

trap 'kill "$XRAY_PID" "$CLOUDFLARED_PID" 2>/dev/null; wait 2>/dev/null; exit 0' INT TERM

# 任一进程退出则容器退出，交由 Docker 的 restart 策略拉起
while kill -0 "$XRAY_PID" 2>/dev/null && kill -0 "$CLOUDFLARED_PID" 2>/dev/null; do
    sleep 2
done

log "Xray 或 Cloudflared 已退出，容器即将退出"
kill "$XRAY_PID" "$CLOUDFLARED_PID" 2>/dev/null || true
exit 1
