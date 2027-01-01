#!/bin/bash
set -uo pipefail

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

REPO="/mnt/backup/borg-repo"
SOURCE="/mnt/storage"
IMMICH_COMPOSE="/opt/immich/docker-compose.yml"
VZDUMP_DIR="/mnt/storage/backups/vzdump/dump"

# Shares check-storage.sh's ntfy topic. A missing topic must not stop the
# backup itself, so this only logs.
ENV_FILE="/usr/local/etc/check-storage.env"
# shellcheck disable=SC1090
[ -f "$ENV_FILE" ] && source "$ENV_FILE"

FAILURES=()

log() {
  echo "$(date '+%F %T') $*"
}

# Pushes a result to Gatus on the Pi (pi/gatus/config.yaml). Fails if Gatus
# isn't configured or reachable, so the caller can alert another way.
push_gatus() {
  local key="$1" success="$2" error="${3:-}"
  [ -n "${GATUS_URL:-}" ] && [ -n "${GATUS_PUSH_TOKEN:-}" ] || return 1
  curl -fsS --max-time 10 --retry 3 -o /dev/null -G -X POST \
    -H "Authorization: Bearer $GATUS_PUSH_TOKEN" \
    --data-urlencode "success=$success" --data-urlencode "error=$error" \
    "$GATUS_URL/api/v1/endpoints/$key/external"
}

alert_ntfy() {
  if [ -z "${NTFY_TOPIC:-}" ]; then
    log "NTFY_TOPIC not set in $ENV_FILE, no alert sent"
    return
  fi
  curl -fsS --max-time 10 --retry 3 -H "Priority: high" -d "$1" \
    "https://ntfy.sh/$NTFY_TOPIC" >/dev/null || log "Could not send ntfy alert"
}

# Proxmox dumps the Home Assistant VM at 02:30 (jobs.cfg). The .vma.zst only
# gets its final name once the dump succeeds.
check_vm_dump() {
  if [ -n "$(find "$VZDUMP_DIR" -name 'vzdump-qemu-111-*.vma.zst' -mmin -180 2>/dev/null)" ]; then
    push_gatus backups_homeassistant-vm true
    return
  fi
  log "No recent Home Assistant VM dump in $VZDUMP_DIR"
  push_gatus backups_homeassistant-vm false "no dump in the last 3 hours" ||
    alert_ntfy "Homelab backup problem: no Home Assistant VM dump in the last 3 hours"
}

# Runs a step and records a failure without aborting.
step() {
  local name="$1" rc=0
  shift
  "$@" || rc=$?
  if [ "$rc" -ne 0 ]; then
    log "$name failed (exit $rc)"
    FAILURES+=("$name (exit $rc)")
  fi
  return "$rc"
}

# Borg exits 1 for warnings (e.g. a file changed while being read); the
# archive is still usable, so only other non-zero codes count as failures.
# shellcheck disable=SC2329 # invoked through step
run_borg() {
  local rc=0
  borg "$@" || rc=$?
  if [ "$rc" -eq 1 ]; then
    log "borg $1 finished with warnings"
    return 0
  fi
  return "$rc"
}

# Runs on every exit, so a failed backup never leaves services stopped.
# shellcheck disable=SC2329 # invoked by the EXIT trap
finish() {
  local rc=$?
  trap - EXIT
  trap '' HUP INT TERM

  step "Immich restart" pct exec 101 -- docker compose -f "$IMMICH_COMPOSE" up -d
  step "FileBrowser restart" pct exec 105 -- systemctl start filebrowser

  if [ "$rc" -ne 0 ]; then
    FAILURES+=("interrupted (exit $rc)")
  fi
  if [ "${#FAILURES[@]}" -eq 0 ]; then
    log "Backup finished successfully"
    push_gatus backups_borg true
    exit 0
  fi

  local summary
  summary=$(printf '%s, ' "${FAILURES[@]}")
  log "Backup finished with failures: ${summary%, }"
  push_gatus backups_borg false "${summary%, }" ||
    alert_ntfy "Homelab backup problem: ${summary%, }. See /var/log/borg-backup.log"
  exit 1
}
trap finish EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

log "Backup started"
check_vm_dump

# Stop services for a consistent backup
step "Immich stop" pct exec 101 -- docker compose -f "$IMMICH_COMPOSE" down
step "FileBrowser stop" pct exec 105 -- systemctl stop filebrowser

# Only prune once a new archive exists. Keep 7 daily, 4 weekly, 6 monthly.
if step "borg create" run_borg create --compression zstd,3 \
  "$REPO::{now:%Y-%m-%d}" "$SOURCE"; then
  step "borg prune" run_borg prune --keep-daily=7 --keep-weekly=4 --keep-monthly=6 "$REPO"
  step "borg compact" run_borg compact "$REPO"
fi

# finish() reports recorded failures; a normal end is not itself an error
exit 0
