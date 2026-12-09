# Argosbx Xray Vless-ws-enc + Cloudflare 固定隧道 Docker 镜像

把 [argosbx](https://github.com/yonggekkk/argosbx) 中的 **Xray 内核 + Vless-ws-enc 协议 + Cloudflare 固定隧道（Argo）** 单独抽出来，做成一个轻量 Docker 镜像。

端口、隧道域名、隧道 Token 全部通过环境变量配置，适合直接部署在 VPS / NAS / 容器平台上。

## 功能

- Xray 内核，启用 `vless + websocket + VLESS Encryption`
- Cloudflared 固定隧道（Token 模式），走 Cloudflare CDN
- 自动生成 / 持久化 UUID
- 自动生成 / 持久化 VLESS Encryption 密钥对（ML-KEM-768）
- 自动输出 `vless://` 分享链接（443 TLS 与 80 两个版本）
- 支持自定义 CDN 优选地址和客户端端口
- 任一进程异常退出时容器退出，由 `restart` 策略自动拉起
- 支持 `linux/amd64`、`linux/arm64`

## 环境变量

| 变量 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- |
| `VLESS_PORT` | 否 | `10000` | Vless-ws-enc 本地监听端口，**必须与 Cloudflare 隧道回源端口一致** |
| `CF_DOMAIN` | 是 | 无 | Cloudflare 固定隧道绑定的公网域名，如 `vm.example.com` |
| `CF_TOKEN` | 是 | 无 | Cloudflare 固定隧道 Token |
| `UUID` | 否 | 自动生成 | 客户端 UUID，留空则生成后保存到 `./data/uuid` |
| `WS_PATH` | 否 | `/<UUID>-vw` | WebSocket 路径 |
| `CDN_ADDRESS` | 否 | `CF_DOMAIN` | 客户端连接的 CDN 地址 / 优选 IP / 优选域名 |
| `CDN_PORT` | 否 | `443` | 客户端 TLS 连接端口（Cloudflare 支持的 HTTPS 端口） |
| `VLESS_ENCRYPTION_KEY` | 否 | 自动生成 | 客户端 `encryption` 值 |
| `VLESS_DECRYPTION_KEY` | 否 | 自动生成 | 服务端 `decryption` 值，必须与 encryption 配对 |
| `XRAY_ONLY` | 否 | `0` | 调试用，设为 `1` 时只启动 Xray，不启动隧道 |
| `TZ` | 否 | `Asia/Shanghai` | 时区 |

> VLESS Encryption 的 `encryption` 值很长（约 1600 字符），建议留空自动生成并持久化到 `./data/enkey`，不要手动复制。
> `VLESS_ENCRYPTION_KEY` 与 `VLESS_DECRYPTION_KEY` 必须成对提供，只填一个会报错。
> 因此生成的分享链接也会非常长，这是正常的，请完整复制。

## Cloudflare 固定隧道设置

1. 进入 Cloudflare Zero Trust → Networks → Tunnels，创建隧道并复制 **Token**。
2. 在隧道的 `Public Hostname` 中添加：
   - 域名：你的 `CF_DOMAIN`
   - Service：`HTTP` → `localhost:VLESS_PORT`

   > 端口必须与 `VLESS_PORT` 完全一致。cloudflared 与 Xray 在同一个容器内，`localhost` 就是容器自身。
3. 确保该域名已 CNAME 到 `<tunnel-id>.cfargotunnel.com`（添加 Public Hostname 时通常会自动完成）。

## 关于 CDN 参考链接

你提供的参考链接：

```text
vless://c88f9386-...@www.shopify.com:8443?...&sni=bnm.529106.xyz&type=xhttp...
```

它体现的是「客户端连接地址 / SNI / 端口」分离的用法，对应到本项目：

| 参考链接字段 | 本项目变量 | 说明 |
| :--- | :--- | :--- |
| `add=www.shopify.com` | `CDN_ADDRESS` | 客户端实际连接的 CDN 优选地址 |
| `sni=bnm.529106.xyz` | `CF_DOMAIN` | 固定隧道域名，同时作为 `host` / `sni` |
| `port=8443` | `CDN_PORT` | 客户端连接的 Cloudflare HTTPS 端口 |

注意：参考链接使用的是 `xhttp + encryption=none`，本项目使用的是 `ws + VLESS Encryption`，协议不同，但 CDN 地址 / SNI / 端口的使用方式一致。

## 快速开始

### 方式一：docker compose（推荐）

```bash
cp .env.example .env
# 编辑 .env，至少填写 CF_DOMAIN 与 CF_TOKEN
docker compose up -d --build
```

查看节点链接：

```bash
docker logs argosbx-xray-docker | grep 'vless://'
```

停止 / 更新：

```bash
docker compose down
docker compose up -d --build
```

### 方式二：docker run（不使用 compose）

```bash
docker build -t argosbx-xray-docker:latest .

docker run -d \
  --name argosbx-xray-docker \
  --restart unless-stopped \
  -e VLESS_PORT=10000 \
  -e CF_DOMAIN=vm.example.com \
  -e CF_TOKEN=你的隧道Token \
  -v "$(pwd)/data:/data" \
  -p 10000:10000 \
  argosbx-xray-docker:latest
```

只走 CDN 时可以去掉 `-p 10000:10000`。

## 只用 CDN，不开放端口

固定隧道由 cloudflared 主动外连，无需在防火墙开放 `VLESS_PORT`。
如果只通过 CDN 使用，可以删除 `docker-compose.yaml` 中的 `ports` 映射。

## 镜像来源与版本固定

构建时直接复用官方镜像中的可执行文件，不依赖从 GitHub Releases 直接下载：

- `ghcr.io/xtls/xray-core:latest`
- `cloudflare/cloudflared:latest`

需要固定版本时：

```bash
docker build \
  --build-arg XRAY_IMAGE=ghcr.io/xtls/xray-core:<版本> \
  --build-arg CLOUDFLARED_IMAGE=cloudflare/cloudflared:2026.12.0 \
  -t argosbx-xray-docker:latest .
```

## 构建与发布

多架构构建并推送（以 Docker Hub 为例）：

```bash
docker buildx build \
  --platform linux/amd64,linux/arm64 \
  -t 你的仓库/argosbx-xray-docker:latest --push .
```

推送到 GitHub Container Registry（GHCR）：

```bash
echo "$GITHUB_TOKEN" | docker login ghcr.io -u 你的用户名 --password-stdin
docker buildx build \
  --platform linux/amd64,linux/arm64 \
  -t ghcr.io/你的用户名/argosbx-xray-docker:latest --push .
```

仓库已内置 `.github/workflows/docker-publish.yml`，推送到 GitHub 后可在 Actions 中自动构建并推送 GHCR 镜像。

## 使用已发布的镜像

把 `docker-compose.yaml` 中的 `build` 段删除，并将 `image` 改为你的镜像地址：

```yaml
services:
  argosbx-xray:
    image: ghcr.io/你的用户名/argosbx-xray-docker:latest
    # build:
    #   context: .
    #   dockerfile: Dockerfile
```

## 目录说明

```text
.
├── Dockerfile                 # 镜像构建
├── entrypoint.sh              # 生成配置、启动 xray / cloudflared、输出链接
├── docker-compose.yaml        # 一键部署
├── .env.example               # 环境变量示例
├── .dockerignore
├── .gitignore
├── README.md
├── LICENSE
└── .github/workflows/
    └── docker-publish.yml     # 自动构建并推送 GHCR
```

运行时生成的 `data/` 目录会保存：

- `uuid`：客户端 UUID
- `dekey` / `enkey`：VLESS Encryption 服务端 / 客户端密钥
- `config.json`：自动生成的 Xray 配置

这些文件已被 `.gitignore` 忽略。

## 二次开发

- 修改协议、路由或出站：编辑 `entrypoint.sh` 中生成 `config.json` 的段落
- 修改隧道启动参数：编辑 `entrypoint.sh` 中的 `cloudflared tunnel ...` 命令
- 修改后重新构建并启动：`docker compose up -d --build`
- 只想本地调试 Xray、不启动隧道：

  ```bash
  docker run --rm -it \
    -e CF_DOMAIN=vm.example.com \
    -e XRAY_ONLY=1 \
    -v "$(pwd)/data:/data" \
    -p 10000:10000 \
    argosbx-xray-docker:latest
  ```

  此时无需真实的 `CF_TOKEN`，生成的 `data/config.json` 可直接用于排查问题。

- 更换 VLESS Encryption 密钥对：删除 `./data/dekey` 与 `./data/enkey` 后重启容器，或同时设置两个密钥环境变量
- `DATA_DIR` 可在运行时覆盖配置与密钥的保存目录，默认 `/data`

## 上游与许可

- 上游项目：[yonggekkk/argosbx](https://github.com/yonggekkk/argosbx)
- 本项目仅抽取其中的 Xray Vless-ws-enc + Argo 固定隧道功能
- 许可证：GPL-3.0（见 `LICENSE`）
