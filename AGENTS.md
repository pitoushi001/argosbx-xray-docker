# AGENTS.md

Single-protocol Docker image: Xray (`vless` + `ws` + VLESS Encryption) behind a token-mode
Cloudflare Tunnel. User-facing docs and all log strings are Chinese — keep new ones Chinese.

## Layout / wiring

- `entrypoint.sh` is the entire application. It validates env vars, generates `/data/config.json`,
  prints the `vless://` links, then runs `xray` and `cloudflared` side by side. There is no other source code.
- `Dockerfile` copies only `entrypoint.sh`; `xray` and `cloudflared` binaries come from the upstream
  `:latest` images. Pin them with `--build-arg XRAY_IMAGE=... --build-arg CLOUDFLARED_IMAGE=...`.
- `.dockerignore` excludes `README.md` and `docker-compose.yaml`. A new runtime file also needs a `COPY`.
- README holds the env-var table; update it when adding/renaming a variable.

## Verification (no test suite, no linter, no CI tests)

- `sh -n entrypoint.sh` — syntax only.
- Real check is build + boot: `docker compose up -d --build`, then
  `docker logs argosbx-xray-docker 2>&1 | grep 'vless://'`. Links exist only in logs.
- `docker compose restart` does **not** pick up `entrypoint.sh` edits — always `up -d --build`.
- Tunnel-free smoke test: `XRAY_ONLY=1` skips `cloudflared` and the `CF_TOKEN` check, but `CF_DOMAIN`
  is still required, and `data/config.json` still gets generated for inspection.

## Gotchas that cause wrong guesses

- `entrypoint.sh` is POSIX `sh` on Alpine (busybox): no bashisms; `set -eu` means every variable
  needs a default expansion before use.
- VLESS Encryption is a keypair: `VLESS_ENCRYPTION_KEY` (client) must be supplied together with
  `VLESS_DECRYPTION_KEY` (server) — one alone is a hard error. If both are omitted, keys are generated
  by `xray vlessenc` and parsed with `awk -F'"'`; that parsing depends on the exact
  `"encryption"` / `"decryption"` output keys.
- `config.json` is written from an unquoted `<<EOF` heredoc, so `${VAR}` expands. Escape literal `$`.
- `data/` (gitignored, mounted at `/data`) holds `uuid`, `dekey`, `enkey`, `config.json`. Deleting
  `dekey`+`enkey` regenerates the pair and invalidates previously shared links. Without a mounted
  volume, every container start produces new credentials.
- `VLESS_PORT` must match the tunnel's public-hostname origin (`http://localhost:VLESS_PORT`), which
  lives in the Cloudflare dashboard — not in this repo. Tunnel ingress is token-only; there is no
  local ingress file to edit.
- Client dials `CDN_ADDRESS:CDN_PORT`; `host`/`sni` stay `CF_DOMAIN`. Do not collapse the two.

## CI

`.github/workflows/docker-publish.yml` runs buildx for `linux/amd64,linux/arm64`; it pushes to GHCR
only on `main` and `v*` tags, PRs build without pushing.
