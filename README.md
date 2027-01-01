# BloodTower

**BloodTower** (`v0.1.0`) is an open-source, first-party [Blood](https://blood-lang.org) drop-in replacement for [Watchtower](https://github.com/nickfedor/watchtower) — built as a companion reference project to [BitBlood](https://github.com/anomalyco/bitblood).

It watches Docker containers over `/var/run/docker.sock`, pulls updated OCI images on a 5- or 6-field timezone-aware cron schedule, losslessly recreates updated containers (preserving mounts, env, ports, GPU `DeviceRequests`, networks, labels, and restart policies), verifies running/healthcheck status with **automatic rollback** on failure, persists update history in `bsqlite`, sends optional webhook notifications, and serves a minimal built-in dark Web UI + JSON API.

## Architecture

BloodTower follows the Blood pure-core / capability-isolated daemon split:

| Package | Capabilities | Responsibilities |
|---|---|---|
| `packages/bloodtower_core` | `caps: []` (0 lint findings) | Watchtower + BloodTower env/label config & filtering, dependency + self-update ordering, 5/6-field cron parser/evaluator with TZ/DST support, HTTP/1.1 + Docker Engine API models & lossless container-recreate payload builder, pure update & automatic rollback state machine verified with `pkg/verify` |
| `packages/bloodtower` | `std.sys.Host`, `http`, `tls`, `bsqlite` | Native HTTP/1.1 client over Unix domain socket (`std.sys.Unix`), `bsqlite` history store (`runs` & `container_events`), optional generic JSON / Discord webhook notifications (`http.ClientFetch`), built-in dark Web UI & JSON API (`http.App` on `:8080`), CLI & scheduler daemon |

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
| `WATCHTOWER_NOTIFICATION_URL` | `BLOODTOWER_WEBHOOK_URL` | — | Optional HTTP(S) JSON webhook, Discord webhook URL, or `discord://token@id` |
| — | `BLOODTOWER_PORT` | `8080` | Web UI & JSON API port |
| — | `BLOODTOWER_BIND` | `0.0.0.0` | Web UI & JSON API bind IP |
| — | `BLOODTOWER_DB` | `/data/bloodtower.db` | SQLite history database path |

### Container Labels

Both Watchtower (`com.centurylinklabs.watchtower.*`) and BloodTower (`com.bloodtower.*`) labels are supported, with `com.bloodtower.*` taking precedence when both are present:

- `com.centurylinklabs.watchtower.enable` / `com.bloodtower.enable`
- `com.centurylinklabs.watchtower.monitor-only` / `com.bloodtower.monitor-only`
- `com.centurylinklabs.watchtower.depends-on` / `com.bloodtower.depends-on`
- `com.centurylinklabs.watchtower.scope` / `com.bloodtower.scope`
- `com.centurylinklabs.watchtower.stop-signal` / `com.bloodtower.stop-signal`
- `com.centurylinklabs.watchtower.no-pull` / `com.bloodtower.no-pull`
- `com.centurylinklabs.watchtower.no-restart` / `com.bloodtower.no-restart`

## Web UI & JSON API

Served natively via `http.App` on port `8080` (configurable with `--port`):

- `GET /` — Built-in dark status dashboard with container inventory, history log, and manual dry-run / update buttons.
- `GET /health` — Health check endpoint (`{"status":"ok","version":"0.1.0","docker_connected":true,"running":false}`).
- `GET /api/status` — Current schedule, next run epoch, policy flags, last run summary, and managed container list.
- `GET /api/history` — Recent update runs and per-container events from SQLite (`bsqlite`).
- `POST /api/run` — Trigger an immediate check (`?dry_run=true` or JSON body `{"dry_run":true}`).

## CLI Usage

```sh
# Daemon mode (uses WATCHTOWER_* / BLOODTOWER_* env vars + CLI overrides)
bloodtower --socket /var/run/docker.sock --port 8080 --db /data/bloodtower.db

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
