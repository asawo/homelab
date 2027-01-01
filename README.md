# Homelab

Configuration files for my homelab services running on Proxmox VE 9.1.

## Network

| Host          | DNS             | Role                                       |
| ------------- | --------------- | ------------------------------------------ |
| pve           | pve.lan         | Proxmox hypervisor                         |
| router        | router.home     | GL.iNet Flint 2: gateway, DNS, ad blocking |
| monitoring    | monitoring.home | Metrics, logs, uptime, alerting (LXC 108)  |
| immich        | photos.home     | Photo management (LXC 101)                 |
| filebrowser   | nas.home        | File browser (LXC 105)                     |
| actualbudget  | budget.home     | Personal finance / budgeting (LXC 109)     |
| homeassistant | ha.home         | Home automation (VM 111)                   |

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

### AdGuard Home (router)

- Runs on the GL.iNet Flint 2 (`192.168.8.1`), web UI at `http://router.home/adguard`. GL.iNet starts AdGuard with `--glinet`, which accepts only a router admin session: sign in at `http://router.home` first. AdGuard's own login has no effect. Resolver for the whole LAN and, through the router's Tailscale IP, the tailnet's only Global nameserver
- Turned on in the GL.iNet panel with **AdGuard Home Handle Client Requests**, which sends LAN queries straight to AdGuard on port 3053 so it sees real client IPs
- Config is `/etc/AdGuardHome/config.yaml` on the router, not tracked here (contains the admin password hash). It survived a firmware upgrade, but recheck DNS after each one
- The router joins the tailnet with key expiry disabled and no subnet routes or exit node. GL.iNet changes the router's local domain from `lan` to the tailnet name while Tailscale is on, so `pve.lan` works only because of an AdGuard rewrite
- Upstream DNS: Cloudflare + Quad9 (unfiltered) + Google over DoH, `parallel` mode, AdGuard's own unfiltered DoH as `fallback_dns` — moved off plain UDP/single-provider (Cloudflare-only, `load_balance`) after diagnosing recurring 20s UDP timeouts stalling queries
- `router.home` must be in the router's admin allowlist (`uci add_list oui-httpd.main.allowed_host='router.home'; uci commit oui-httpd`)
- `/adguard` is a redirect to GL.iNet's built-in `/adguardhome/` proxy, defined in `/etc/nginx/gl-conf.d/adguard-shortcut.conf` on the router and listed in `/etc/sysupgrade.conf` so firmware upgrades keep it
- Rate limit is off, because AdGuard applies it per /24 and the whole LAN is one /24. The router's firewall keeps ports 53, 3000 and 3053 closed to the internet
- No Grafana dashboard: `--glinet` also rejects the stats exporter's login, so use AdGuard's own UI for query stats. Logs are not shipped to Loki
- CT 107 is the previous AdGuard host, kept as a rollback until it is retired

GL.iNet redirects DNS to AdGuard only for LAN clients. Tailscale clients need this in `/etc/firewall.user` on the router:

```sh
for ipt in iptables ip6tables; do
    for proto in udp tcp; do
        $ipt -w 5 -t nat -C PREROUTING -i tailscale0 -p $proto --dport 53 -m addrtype --dst-type LOCAL -j REDIRECT --to-ports 3053 2>/dev/null || \
            $ipt -w 5 -t nat -A PREROUTING -i tailscale0 -p $proto --dport 53 -m addrtype --dst-type LOCAL -j REDIRECT --to-ports 3053
    done
done
```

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

### Kindle weather dashboard

- Jailbroken Kindle Paperwhite (11th gen, firmware 5.18.6) showing a weather image rendered by Home Assistant
- Rendered by [hass-eink-dashboard](https://github.com/cryptomilk/hass-eink-dashboard), which needs no headless browser (the HA VM doesn't have the RAM for one)
- Fetched by [kndl-online-screensaver](https://codeberg.org/cryptomilk/kndl-online-screensaver) hourly, or every 3 hours from midnight to 6am. Its README asks for KUAL and the `linkss` hack; neither is needed here
- Weather comes from Open-Meteo through `rest_command` and a template entity in `homeassistant/configuration.yaml`. HA's built-in Open-Meteo integration counts days in UTC, which shifts daily highs and lows in Japan
- The image URL needs no login, so keep anything sensitive off the dashboard

To reinstall:

1. `just push-homeassistant`, `just install-kindle-renderer`, then `just restart-homeassistant`
2. In HA, set the units of `weather.open_meteo` to °C and mm (only needed if HA uses US units)
3. Add the E-Ink Dashboard integration: Custom, 1236 × 1648, 300 PPI, portrait, pull only, 900 second interval
4. Fill in the placeholders in `kindle/layout.js` and paste it into the browser console on the HA page
5. Plug in the Kindle and run `just setup-kindle http://<ha-ip>/api/eink_dashboard/<entry-id>/image.png`
6. Eject it, tap **Dashboard On** in the library, and put it to sleep
7. Add `kindle/low-battery-automation.yaml` as an automation in HA

Tap **Dashboard Off** before connecting the Kindle over USB. The dashboard editor's preview shows raw templates; use **Show rendered image** instead.

### Monitoring (CT 108)

- Docker Compose: Prometheus, Grafana, Loki, Alertmanager, `prometheus-pve-exporter` (agentless host + per-CT metrics via the Proxmox API), and `blackbox_exporter` (HTTP and DNS uptime checks)
- In scope for metrics/uptime: Immich, FileBrowser, AdGuard, Actual Budget, and the host itself
- Logs: the Docker-based LXCs (Immich, AdGuard, Actual Budget) ship container logs straight to Loki via a per-container Alloy sidecar (`loki.source.docker`); FileBrowser ships journald straight to Loki via a native Alloy install (`monitoring/alloy-native.alloy`/`.service`, standalone binary, no Docker). No central relay — every source pushes directly to Loki
  - The host itself is deliberately **not** in scope for log shipping — it's the bare Proxmox hypervisor, and installing anything extra directly on it (even a lightweight native binary) was ruled out; `check-storage.sh` remains its only monitoring
  - An earlier design used `systemd-journal-remote`/`-upload` (part of systemd itself, near-zero footprint) to fan the 4 journald-only sources into one shared receiver on CT 108. Abandoned after hitting an unresolved upstream `systemd-journal-remote`/`libmicrohttpd` chunked-transfer-encoding bug that corrupted the stream and crash-looped the client — see git history for the investigation
- Alerting goes to ntfy.sh via a webhook bridge, reusing the same `NTFY_TOPIC` convention as `proxmox/check-storage.env` — covers container/host-down, resource saturation, and failed HTTP checks. `check-storage.sh`'s own alerting and auto-remediation are separate and untouched
- Metrics retained 30 days, logs 14 days — disk isn't the constraint (plenty of free space on the DAS), host RAM is; sized deliberately lean (~4GB available on the host) with hard per-sidecar memory limits
- Grafana is internal only (Tailscale/LAN-only), same trust model as every other service here — no public exposure, no reverse proxy
- `.env` is gitignored (contains a Proxmox API token and Grafana admin password) — see `.env.example` for template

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
just push-actualbudget # Push Actual Budget docker-compose
just push-homeassistant # Push HA configuration.yaml (config-checked, rolled back on failure)
just install-kindle-renderer # Install the E-Ink Dashboard integration in HA
just setup-kindle <url> # Copy the dashboard client to a Kindle mounted over USB
just ssh [target]      # SSH into pve, immich, filebrowser, adguard, monitoring, or actualbudget
just logs [target]     # Tail logs (immich, filebrowser, adguard, backup, storage-check, monitoring, actualbudget, homeassistant)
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
