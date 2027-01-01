<div align="center">

<img src="docs/hero-banner.png" alt="BloodTower — Updates your Docker containers. Rolls back the ones that break." width="100%">

# 🩸 BloodTower

**Updates your Docker containers. Rolls back the ones that break.**

Drop-in [Watchtower](https://github.com/containrrr/watchtower) replacement written in pure [Blood](https://blood-lang.org) · Companion to [BitBlood](https://github.com/rogersau/bitblood)

[![Release](https://img.shields.io/badge/Release-v0.3.0-dc1f3a?style=flat-square)](https://github.com/rogersau/bloodtower/releases)
[![Tests](https://img.shields.io/badge/Tests-56%2F56%20Passing-16a34a?style=flat-square)](packages)
[![Idle RAM](https://img.shields.io/badge/Idle%20RAM-1.87%20MiB-141414?style=flat-square)](#resource-footprint)
[![Docker](https://img.shields.io/badge/Docker-13.2%20MB%20(scratch)-141414?style=flat-square)](Dockerfile)
[![Verified Core](https://img.shields.io/badge/Verified%20Core-caps%3A%20%5B%5D-343230?style=flat-square)](#architecture)
[![License: MIT](https://img.shields.io/badge/License-MIT-343230?style=flat-square)](LICENSE)

</div>

---

BloodTower watches Docker containers over `/var/run/docker.sock`, updates them on a 5- or 6-field timezone-aware cron schedule, losslessly recreates them (preserving mounts, env, ports, GPU `DeviceRequests`, networks, labels, and restart policies), verifies running and `HEALTHCHECK` status with **automatic rollback**, continuously auto-heals unhealthy containers, persists history in `bsqlite`, escalates unrecoverable failures over HMAC-SHA256 signed webhooks, and serves an embedded dark Web UI + JSON API. v0.3.0 adds Watchtower parity for private registry auth, lifecycle hooks, `/v1/update` + Prometheus `/v1/metrics`, multi-provider notifications, and global pull/restart/volume flags.

## Quick Start

Pull the prebuilt multi-arch (`linux/amd64`, `linux/arm64`) image directly from GitHub Container Registry:

```sh
docker pull ghcr.io/rogersau/bloodtower:latest
```

Drop-in `docker-compose.yml` replacement for Watchtower:

```yaml
services:
  bloodtower:
    image: ghcr.io/rogersau/bloodtower:latest
    container_name: bloodtower
    restart: unless-stopped
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - ./bloodtower-data:/data
    ports:
      - "8080:8080"
    environment:
      - TZ=Australia/Sydney
      - WATCHTOWER_SCHEDULE=0 0 3 * * *
      - WATCHTOWER_CLEANUP=true
      - BLOODTOWER_AUTOHEAL=true
      - BLOODTOWER_SOAK_SECONDS=15m
```

## Resource Footprint

Measured live watching 15 Docker containers with the embedded Web UI, `bsqlite` history store, and 30s watchdog active:

| Metric | Measured Value |
|---|---|
| Live idle RAM | **1.87 MiB** (`1.46%` of 128 MiB limit) |
| Live idle CPU | **0.07%** |
| Docker image (`FROM scratch`) | **13.2 MB** (includes `tzdata`, CA certs, `busybox` healthcheck) |
| Native release binary | **6.6 MB** (zero GC, zero runtime VM) |
| Test & lint status | **56/56** passing (`verify.Model` + `verify.property` + Unix-socket E2E), **0** lint findings |

### v0.3.0 Watchtower Parity Features

- **Private registry auth** — resolves per-image credentials from Docker `config.json` (`--docker-config` / `DOCKER_CONFIG` / `BLOODTOWER_DOCKER_CONFIG`, default `/config.json`, with `~/.docker/config.json` fallback) supporting base64 `"auth"` and username/password entries, falling back to `REPO_USER`/`REPO_PASS`, and sends `X-Registry-Auth` on `POST /images/create`.
- **Watchtower HTTP API & Prometheus metrics** — `POST /v1/update` (and `GET /v1/update`) triggers an update cycle (`202` accepted); `GET /v1/metrics` (alias `/metrics`) exposes Prometheus metrics with `bloodtower_*` counters plus Watchtower-compatible `watchtower_scans_total`, `watchtower_containers_scanned`, `watchtower_containers_updated`, `watchtower_containers_failed`, and `watchtower_containers_skipped`. Protect them with `--api-token` / `WATCHTOWER_HTTP_API_TOKEN`; disable metrics with `--no-metrics` / `WATCHTOWER_HTTP_API_METRICS=false`.
- **Lifecycle hooks** — `pre-check`, `pre-update`, `post-update`, and `post-check` labels execute commands inside running containers via Docker exec when `--lifecycle-hooks` / `WATCHTOWER_LIFECYCLE_HOOKS=true`; `pre-update` exit code `75` cleanly skips the container without stopping or replacing it, while any other non-zero exit aborts safely and emits an incident.
- **Multi-provider notifications** — `WATCHTOWER_NOTIFICATION_URL` / `--webhook` resolves Slack (`slack://T/B/C`), Telegram (`telegram://token@telegram?chats=123`), ntfy (`ntfy://host/topic`), and Gotify (`gotify://host/token`) URLs with provider-specific payloads, alongside Discord (`discord://token@id`) and generic JSON webhooks.
- **Global update flags** — `--no-pull` / `WATCHTOWER_NO_PULL` and `--no-restart` / `WATCHTOWER_NO_RESTART` (with per-container label overrides), `--remove-volumes` / `WATCHTOWER_REMOVE_VOLUMES` (removes old containers with `v=1`), plus `--lifecycle-hooks`, `--api-token`, `--no-metrics`, and `--docker-config`.

### Recovery & Escalation Features

- **Watchdog auto-heal** — periodic health checks (`--watchdog-interval`, default 30s) auto-restart containers that are `unhealthy`, `restarting`, OOM-killed, or exited non-zero, with exponential backoff (30s → 300s) and a per-container circuit breaker (`--max-restarts`, `--no-autoheal`). BloodTower never auto-restarts itself.
- **Post-update soak & delayed rollback** — with `--cleanup`, the previous image is retained for `--soak-secs` (default 900s, persisted in SQLite across daemon restarts). If the updated container becomes unhealthy inside the soak window, the watchdog rolls it back to the previous image; if it stays healthy, the old image is cleaned up after the window.
- **Startup orphan recovery** — on daemon startup, orphaned `<name>.bloodtower-old-*` backups left by an interrupted update are restored when the primary is missing/broken, or removed when the primary is healthy and running.
- **Shared-network cascade recreate** — when a parent container referenced by `network_mode: container:<parent>` is replaced, dependent containers are automatically recreated to follow the new parent container ID.
- **HMAC-signed escalation webhooks** — incidents (failed/rolled-back updates, delayed rollbacks, circuit breaker trips, manual rollbacks, test escalations) are persisted in SQLite and optionally POSTed via `--escalation-webhook` with `X-BloodTower-Event`, `X-BloodTower-Container`, and `X-BloodTower-Signature: sha256=<hmac>` (`--escalation-secret`), including decoded Docker logs and health diagnostics.

## Architecture

BloodTower follows the Blood pure-core / capability-isolated daemon split:

| Package | Capabilities | Responsibilities |
|---|---|---|
| `packages/bloodtower_core` | `caps: []` (0 lint findings) | Watchtower + BloodTower env/label config & filtering, dependency + self-update ordering, 5/6-field cron parser/evaluator with TZ/DST support, HTTP/1.1 + Docker Engine API models & lossless container-recreate payload builder, pure update & automatic rollback state machine, pure watchdog/soak/orphan-recovery/escalation logic verified with `pkg/verify` |
| `packages/bloodtower` | `std.sys.Host`, `http`, `tls`, `bsqlite` | Native HTTP/1.1 client over Unix domain socket (`std.sys.Unix`), `bsqlite` history store (`runs`, `container_events`, `soak_records` & `incidents`), private registry auth (`X-Registry-Auth`), lifecycle hook execution, optional generic JSON / Discord / Slack / Telegram / ntfy / Gotify webhook notifications, signed escalation webhooks (`http.ClientFetch`), built-in dark Web UI & JSON API (`http.App` on `:8080`), Watchtower `/v1/update` + Prometheus `/v1/metrics`, CLI, scheduler daemon & watchdog |

### Automatic Rollback Safety Invariants

The pure `bloodtower_core.updater.UpdateMachine` is verified with both randomized property tests (`verify.property`) and exhaustive state-space exploration (`verify.Model` + `Spec.explore`):

1. Pulls the image and compares image digest/ID before stopping anything — unchanged images skip with zero mutations.
2. Stops and renames the old container to `<name>.bloodtower-old-<short_id>` rather than deleting it upfront.
3. Creates and starts the replacement container (preserving all `Config`, `HostConfig`, GPU `DeviceRequests`, and primary + secondary `NetworkingConfig` endpoints) and verifies it stays running and passes any Docker `HEALTHCHECK`.
4. Only removes the old container (and optionally cleans up the old image when `WATCHTOWER_CLEANUP=true`) **after** the replacement is verified.
5. On create, network-connect, start, or healthcheck failure, automatically removes the broken replacement, renames the original container back, and restarts it — never deleting the old image.
6. Dependency-ordered (`depends-on` labels and `network_mode: container:...`) with self-update strictly last.

## Drop-in Watchtower Compatibility

### Environment Variables

| Watchtower Variable | BloodTower Override | Default | Description |
|---|---|---|---|
| `TZ` | — | `UTC` | Timezone for cron scheduling (e.g. `Australia/Sydney`, supports DST via OS zoneinfo) |
| `DOCKER_HOST` | `BLOODTOWER_SOCKET` | `/var/run/docker.sock` | Docker Unix domain socket path (`unix://...` supported) |
| `WATCHTOWER_SCHEDULE` | `BLOODTOWER_SCHEDULE` | — | 5-field (`min hr dom mon dow`) or Watchtower 6-field (`sec min hr dom mon dow`, e.g. `0 0 3 * * *`) cron |
| `WATCHTOWER_POLL_INTERVAL` | `BLOODTOWER_POLL_INTERVAL` | `86400` | Poll interval in seconds when no schedule is set |
| `WATCHTOWER_LABEL_ENABLE` | `BLOODTOWER_LABEL_ENABLE` | `false` | Require `enable=true` container label opt-in |
| `WATCHTOWER_MONITOR_ONLY` | `BLOODTOWER_DRY_RUN` | `false` | Check for updates without mutating containers |
| `WATCHTOWER_CLEANUP` | `BLOODTOWER_CLEANUP` | `false` | Remove old images after successful container replacement |
| `WATCHTOWER_INCLUDE_STOPPED` | `BLOODTOWER_INCLUDE_STOPPED` | `false` | Scan stopped containers |
| `WATCHTOWER_REVIVE_STOPPED` | `BLOODTOWER_REVIVE_STOPPED` | `false` | Start updated stopped containers |
| `WATCHTOWER_TIMEOUT` | `BLOODTOWER_STOP_TIMEOUT` | `10` | Graceful stop timeout (`10`, `15s`, `1m`) |
| `WATCHTOWER_HEALTH_TIMEOUT` | `BLOODTOWER_HEALTH_TIMEOUT` | `30` | Max seconds to wait for Docker `HEALTHCHECK` |
| `WATCHTOWER_SCOPE` | `BLOODTOWER_SCOPE` | — | Restrict updates to containers with matching scope label |
| `WATCHTOWER_RUN_ONCE` | `BLOODTOWER_RUN_ONCE` | `false` | Run one cycle and exit |
| `WATCHTOWER_NOTIFICATION_URL` | `BLOODTOWER_WEBHOOK_URL` | — | Optional HTTP(S) JSON webhook, Discord (`discord://token@id`), Slack (`slack://T/B/C`), Telegram (`telegram://token@telegram?chats=123`), ntfy (`ntfy://host/topic`), or Gotify (`gotify://host/token`) |
| — | `BLOODTOWER_PORT` | `8080` | Web UI & JSON API port |
| — | `BLOODTOWER_BIND` | `0.0.0.0` | Web UI & JSON API bind IP |
| — | `BLOODTOWER_DB` | `/data/bloodtower.db` | SQLite history database path |
| — | `BLOODTOWER_AUTOHEAL` | `true` | Enable watchdog auto-heal restarts |
| — | `BLOODTOWER_WATCHDOG_INTERVAL` | `30` | Watchdog tick interval (`30`, `30s`, `1m`) |
| — | `BLOODTOWER_MAX_RESTARTS` | `3` | Max auto-heal restarts per container within the restart window before the circuit breaker opens |
| — | `BLOODTOWER_RESTART_WINDOW` | `900` | Rolling restart window (`900`, `15m`) |
| — | `BLOODTOWER_SOAK_SECONDS` | `900` | Post-update soak window before old-image cleanup / delayed rollback (`0` disables) |
| — | `BLOODTOWER_ESCALATION_WEBHOOK_URL` | — | Escalation incident webhook URL |
| — | `BLOODTOWER_ESCALATION_SECRET` | — | HMAC-SHA256 signing secret for `X-BloodTower-Signature` |
| `WATCHTOWER_NO_PULL` | `BLOODTOWER_NO_PULL` | `false` | Do not pull new images before updating containers (`no-pull` label can override) |
| `WATCHTOWER_NO_RESTART` | `BLOODTOWER_NO_RESTART` | `false` | Do not restart containers after updating (`no-restart` label can override) |
| `WATCHTOWER_REMOVE_VOLUMES` | `BLOODTOWER_REMOVE_VOLUMES` | `false` | Remove anonymous volumes (`v=1`) when removing old containers |
| `WATCHTOWER_LIFECYCLE_HOOKS` | `BLOODTOWER_LIFECYCLE_HOOKS` | `false` | Enable lifecycle hook labels (`pre-check`, `pre-update`, `post-update`, `post-check`) |
| `WATCHTOWER_HTTP_API_TOKEN` | `BLOODTOWER_API_TOKEN` | — | Require `Authorization: Bearer <token>` for `POST /api/*`, `/v1/update`, and `/v1/metrics` |
| `WATCHTOWER_HTTP_API_METRICS` | `BLOODTOWER_METRICS` | `true` | Enable Prometheus `/v1/metrics` and `/metrics` endpoints |
| `DOCKER_CONFIG` | `BLOODTOWER_DOCKER_CONFIG` | `/config.json` | Docker `config.json` path or directory for private registry auth |
| `REPO_USER` / `REPO_PASS` | `BLOODTOWER_REPO_USER` / `BLOODTOWER_REPO_PASS` | — | Fallback registry credentials when no matching `auths` entry exists |

### Container Labels

Both Watchtower (`com.centurylinklabs.watchtower.*`) and BloodTower (`com.bloodtower.*`) labels are supported, with `com.bloodtower.*` taking precedence when both are present:

- `com.centurylinklabs.watchtower.enable` / `com.bloodtower.enable`
- `com.centurylinklabs.watchtower.monitor-only` / `com.bloodtower.monitor-only`
- `com.centurylinklabs.watchtower.depends-on` / `com.bloodtower.depends-on`
- `com.centurylinklabs.watchtower.scope` / `com.bloodtower.scope`
- `com.centurylinklabs.watchtower.stop-signal` / `com.bloodtower.stop-signal`
- `com.centurylinklabs.watchtower.no-pull` / `com.bloodtower.no-pull`
- `com.centurylinklabs.watchtower.no-restart` / `com.bloodtower.no-restart`
- `com.centurylinklabs.watchtower.lifecycle.pre-check` / `com.bloodtower.lifecycle.pre-check`
- `com.centurylinklabs.watchtower.lifecycle.pre-update` / `com.bloodtower.lifecycle.pre-update`
- `com.centurylinklabs.watchtower.lifecycle.post-update` / `com.bloodtower.lifecycle.post-update`
- `com.centurylinklabs.watchtower.lifecycle.post-check` / `com.bloodtower.lifecycle.post-check`

## Web UI & JSON API

Served natively via `http.App` on port `8080` (configurable with `--port`). The upgraded v0.3.0 dark dashboard shows the version badge, Docker status, **Auto-Heal & Soak** card, **Escalation Webhook** status badge, **Test Escalation**, **Check Now (Dry Run)**, and **Run Update Now** buttons, a containers table with per-container **Update**, **Restart**, **Logs** (inline dark log modal), and **Rollback** actions, plus **Recent Incidents & Escalations** and **Recent Events** tables:

- `GET /` — Built-in dark dashboard and controls.
- `GET /health` — Health check endpoint (`{"status":"ok","version":"0.3.0","docker_connected":true,"running":false}`).
- `GET /api/status` — Schedule, policy flags, auto-heal/soak/watchdog/escalation counters, last run summary, and managed container inventory.
- `GET /api/history` — Recent update runs and per-container events from SQLite (`bsqlite`).
- `GET /api/incidents` — Recent escalation incidents (`{"incidents":[...]}`).
- `GET /api/logs?id=<id>&tail=80` — Fetch decoded recent Docker logs for a container via the main-thread broker (returns `{"id":"...","logs":"..."}`, `400`, or `504`).
- `POST /api/run?dry_run=true` — Trigger an immediate check/update cycle (`202` accepted).
- `POST /api/container/update?name=<name>&dry_run=false` — Update a single container (`202`).
- `POST /api/container/restart?id=<id>` — Restart a single container (`202`).
- `POST /api/container/rollback?name=<name>` — Manually roll back a soaked container to its previous image (`202`).
- `POST /api/test-escalation` — Send a synthetic test escalation incident to verify webhook integration (`202`).
- `GET /v1/update` / `POST /v1/update` — Watchtower-compatible immediate update trigger (`202` accepted; Bearer token required when `--api-token` is configured).
- `GET /v1/metrics` (alias `/metrics`) — Prometheus text exposition with `bloodtower_*` and Watchtower-compatible `watchtower_*` metrics (`404` when disabled with `--no-metrics`; Bearer token required when configured).

When `--api-token` / `WATCHTOWER_HTTP_API_TOKEN` is set, `POST /api/*`, `/v1/update`, and `/v1/metrics` require `Authorization: Bearer <token>`.

## CLI Usage

```sh
# Daemon mode (uses WATCHTOWER_* / BLOODTOWER_* env vars + CLI overrides)
bloodtower --socket /var/run/docker.sock --port 8080 --db /data/bloodtower.db \
  --watchdog-interval 30 --soak-secs 900 --max-restarts 3 \
  --escalation-webhook https://hooks.example/bloodtower --escalation-secret "$SECRET"

# Disable watchdog auto-heal restarts
bloodtower --no-autoheal

# v0.3.0 Watchtower parity options
bloodtower --no-pull --no-restart --remove-volumes --lifecycle-hooks \
  --api-token "$API_TOKEN" --docker-config /config.json \
  --webhook 'slack://T1/B2/C3'

# Single dry-run check and exit
bloodtower --run-once --dry-run --label-enable

# Check specific containers once
bloodtower --run-once --dry-run duckdns
```

## Build, Test & Verify

Requires Blood (`0.0.30` in `$HOME/.blood/bin`):

```sh
blood check
blood test
blood lint bloodtower_core
blood lint
blood build --frozen --release -o out/bloodtower bloodtower.main
```

## Shadow Docker Deployment

Test safely alongside an existing Watchtower container in read-only `--dry-run` mode:

```sh
docker compose -f docker-compose.shadow.yml up -d --build
curl http://127.0.0.1:8089/health
curl http://127.0.0.1:8089/api/status
```

## License

MIT — see [LICENSE](LICENSE).
