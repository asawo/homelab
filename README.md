# Homelab

Configuration files for my homelab services running on Proxmox VE 9.1.

## Network

| Host          | DNS             | Role                                      |
| ------------- | --------------- | ----------------------------------------- |
| pve           | pve.lan         | Proxmox hypervisor                        |
| adguard       | adguard.home    | DNS + ad blocking (LXC 107)               |
| monitoring    | monitoring.home | Metrics, logs, uptime, alerting (LXC 108) |
| immich        | photos.home     | Photo management (LXC 101)                |
| filebrowser   | nas.home        | File browser (LXC 105)                    |
| actualbudget  | budget.home     | Personal finance / budgeting (LXC 109)    |
| homeassistant | ha.home         | Home automation (VM 111)                  |

## Services

### Proxmox

- LXC container configs, network interfaces, and fstab
- Storage: `local` (dir) + `local-lvm` (lvmthin) + USB DAS (2x WD Red 1TB)
- Nightly borg backup from `/mnt/storage` to `/mnt/backup` at 3am
- Storage health check every 5 minutes (`proxmox/check-storage.sh`): detects the DAS mounts or a container's bind mount going stale (e.g. after the enclosure loses power), auto-fixes by remounting and/or rebooting the affected container, and alerts via [ntfy.sh](https://ntfy.sh) after 3 failed attempts instead of retrying forever
  - Reads `NTFY_TOPIC` from `/usr/local/etc/check-storage.env` on the host — `check-storage.env` is gitignored, see `check-storage.env.example` for the template
  - Its own ntfy alerting and auto-remediation are unchanged and independent of `monitoring/`

### Immich (CT 101)

- Docker Compose with OpenVINO ML acceleration and GPU passthrough
- `.env` is gitignored (contains DB password) — see `.env.example` for template
- Built-in Prometheus metrics enabled (`IMMICH_TELEMETRY_INCLUDE=all`, ports 8081/8082 on the LAN, same trust model as every other exposed port here); cAdvisor + Alloy sidecars added for observability

### FileBrowser Quantum (CT 105)

- Web-based file browser for the DAS
- Serves `/mnt/storage/files` on port 8080
- Journald forwarded to the central Loki via a native Grafana Alloy install (standalone binary + systemd unit, not Docker — see Monitoring section) (no app-level metrics support)

### AdGuard Home (CT 107)

- Docker Compose, DNS on port 53 (tcp+udp) and web UI on port 3000
- The tailnet's DNS resolver (Tailscale Global nameserver)
- `adguard/conf/AdGuardHome.yaml` is gitignored (contains admin password hash) — recreated via the setup wizard on first run
- cAdvisor + Alloy sidecars added for observability; DNS query/blocked/latency stats scraped by a dedicated exporter running centrally in `monitoring/` (AdGuard has no built-in Prometheus endpoint)
- Upstream DNS: Cloudflare + Quad9 (unfiltered) + Google over DoH, `parallel` mode, AdGuard's own unfiltered DoH as `fallback_dns` — moved off plain UDP/single-provider (Cloudflare-only, `load_balance`) after diagnosing recurring 20s UDP timeouts stalling queries

### Actual Budget (CT 109)

- Docker Compose running the official `actualbudget/actual-server` image
- Web UI on port 5006, data persisted at `/opt/actualbudget/data` (SQLite, not on the DAS — no large-file storage need)
- cAdvisor + Alloy sidecars added for observability — Actual Budget has no built-in Prometheus endpoint, so this is container-stats-only (log level extraction not yet tuned — see `actualbudget/alloy-config.alloy`)

### Home Assistant (VM 111)

- Home Assistant OS VM (q35/OVMF, 2 cores, 1.5 GB) at `http://ha.home` (new HAOS installs serve on port 80, not 8123)
- `homeassistant/configuration.yaml` is tracked (hand-written YAML: baby monitor status sensor and notifications switch); UI-managed config lives in HA and its backups
  - Read and written through the QEMU guest agent, so no SSH add-on is needed; `push-homeassistant` runs `ha core check` and restores the previous file if it fails
- Nightly vzdump at 02:30 to `/mnt/storage/backups/vzdump` (keep 3), picked up by the 3am borg run
- Matter-over-Thread via an SMLIGHT SLZB-06U (Ethernet, Thread RCP) and the OpenThread Border Router add-on
- `vmbr0` has multicast snooping disabled so mDNS/Matter discovery reaches the VM
- Remote access via the Tailscale add-on (no subnet routes or exit node)

### Raspberry Pi (monitoring, being rolled out)

- Replaces CT 108 so that monitoring survives a Proxmox host outage; both run in parallel until cutover
- Gatus (`:8080`): HTTP, ping and DNS checks plus backup results, alerting through ntfy.sh
- Beszel (`:8090`): host, container and disk history. Alerts are set in its UI and stored in its database, not in this repo
- `heartbeat.sh` pings Healthchecks.io every 5 minutes while both are healthy, so losing the Pi, power or internet also alerts
- Uses public DNS and IP addresses instead of AdGuard and `*.home` names, so an AdGuard outage can't block alerts
- First-time setup:
  1. Flash 64-bit Raspberry Pi OS Lite with SSH enabled, and reserve a static IP
  2. Run `ssh <user>@<pi-ip> 'sudo bash -s' < pi/setup.sh` and follow the steps it prints
  3. Fill in `pi/.env`, then run `just push-pi` and `just restart-pi`
  4. Create the Beszel admin account, choose Add System with `/beszel_socket/beszel.sock` as the host, put its key in `pi/.env` with `COMPOSE_PROFILES=agent`, then push and restart again
- Set `PI_HOST` if the Pi isn't at `pi@192.168.8.210`

### Monitoring (CT 108)

- Docker Compose: Prometheus, Grafana, Loki, Alertmanager, `prometheus-pve-exporter` (agentless host + per-CT metrics via the Proxmox API), `blackbox_exporter` (HTTP uptime checks), and an AdGuard metrics exporter
- In scope for metrics/uptime: Immich, FileBrowser, AdGuard, Actual Budget, and the host itself
- Logs: the Docker-based LXCs (Immich, AdGuard, Actual Budget) ship container logs straight to Loki via a per-container Alloy sidecar (`loki.source.docker`); FileBrowser ships journald straight to Loki via a native Alloy install (`monitoring/alloy-native.alloy`/`.service`, standalone binary, no Docker). No central relay — every source pushes directly to Loki
  - The host itself is deliberately **not** in scope for log shipping — it's the bare Proxmox hypervisor, and installing anything extra directly on it (even a lightweight native binary) was ruled out; `check-storage.sh` remains its only monitoring
  - An earlier design used `systemd-journal-remote`/`-upload` (part of systemd itself, near-zero footprint) to fan the 4 journald-only sources into one shared receiver on CT 108. Abandoned after hitting an unresolved upstream `systemd-journal-remote`/`libmicrohttpd` chunked-transfer-encoding bug that corrupted the stream and crash-looped the client — see git history for the investigation
- Alerting goes to ntfy.sh via a webhook bridge, reusing the same `NTFY_TOPIC` convention as `proxmox/check-storage.env` — covers container/host-down, resource saturation, and failed HTTP checks. `check-storage.sh`'s own alerting and auto-remediation are separate and untouched
- Metrics retained 30 days, logs 14 days — disk isn't the constraint (plenty of free space on the DAS), host RAM is; sized deliberately lean (~4GB available on the host) with hard per-sidecar memory limits
- Grafana is internal only (Tailscale/LAN-only), same trust model as every other service here — no public exposure, no reverse proxy
- `.env` is gitignored (contains a Proxmox API token, Grafana admin password, and AdGuard admin credentials) — see `.env.example` for template

## Usage

Requires [just](https://github.com/casey/just).

```
just pull              # Pull all configs from hosts
just diff              # Show what differs between local and host
just push-pve          # Push Proxmox configs (network, fstab, backup, crontab)
just push-immich       # Push Immich configs to the host
just push-adguard      # Push AdGuard Home docker-compose
just push-filebrowser  # Push FileBrowser configs and restart service
just push-monitoring   # Push monitoring stack to CT 108 + native Alloy config to FileBrowser
just push-pi           # Push Raspberry Pi monitoring configs
just diff-pi           # Show what differs between local and the Raspberry Pi
just restart-pi        # Apply pushed configs on the Raspberry Pi
just push-actualbudget # Push Actual Budget docker-compose
just push-homeassistant # Push HA configuration.yaml (config-checked, rolled back on failure)
just ssh [target]      # SSH into pve, immich, filebrowser, adguard, monitoring, pi, or actualbudget
just logs [target]     # Tail logs (immich, filebrowser, adguard, backup, storage-check, monitoring, pi, actualbudget, homeassistant)
just status            # Show container and VM status
just check-storage     # Manually run the storage health check
just update-tailscale  # Upgrade Tailscale on all LXCs that have it installed
just restart-immich    # Restart the Immich docker stack
just restart-adguard   # Restart the AdGuard Home container
just restart-monitoring # Restart the monitoring docker stack
just restart-actualbudget # Restart the Actual Budget container
just restart-homeassistant # Restart Home Assistant Core
```

## Sensitive files

All `.env` files, secrets, keys, and credentials are excluded via `.gitignore`. Use `.env.example` files as templates.
