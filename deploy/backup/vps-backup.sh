#!/bin/bash
# Monthly VPS backup -> Google Drive (rclone remote "gdrive"). Read-only on all sources.
set -uo pipefail
umask 077
REMOTE="gdrive:vps-backups"
KEEP_DAYS=200
NAME="vps-backup-$(date -u +%Y-%m-%dT%H%M%SZ).tar.gz"
WORK="$(mktemp -d /var/tmp/vps-backup.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
exec 9>/run/vps-backup.lock
flock -n 9 || { echo "another backup is running"; exit 1; }

# Only existing paths are included (relative to /).
CANDIDATES=(
  etc/rsshub-webshare.env
  root/.config/rclone
  root/.config/gh
  root/.ssh
  docker/traefik-r8zb
  docker/rsshub-i934
  opt/rsshub
  opt/rsshub-panel
  var/lib/rsshub-docker
  etc/rsshub-docker
  etc/systemd/system/rsshub.service
  etc/systemd/system/rsshub-panel.service
  etc/systemd/system/rsshub-panel-validation.service
  var/lib/docker/volumes/traefik-r8zb_traefik-letsencrypt/_data
  var/lib/docker/volumes/rsshub-docker-staging_redis-data/_data
)
PATHS=()
for p in "${CANDIDATES[@]}"; do [ -e "/$p" ] && PATHS+=("$p") || echo "skip (missing): /$p"; done
for p in etc/sudoers.d/rsshub*; do [ -e "/$p" ] && PATHS+=("$p"); done

echo "creating $NAME"
tar -C / -czf "$WORK/$NAME" \
  --exclude='*/node_modules' --exclude='var/lib/rsshub-docker/releases' \
  --warning=no-file-changed "${PATHS[@]}"
rc=$?
# tar exit 1 = "file changed while reading" (e.g. live Redis AOF): acceptable; >=2 is fatal.
if [ $rc -ge 2 ]; then echo "tar FAILED (rc=$rc)"; exit 1; fi
tar -tzf "$WORK/$NAME" >/dev/null || { echo "archive integrity FAILED"; exit 1; }
echo "archive size: $(du -h "$WORK/$NAME" | cut -f1)"

rclone copyto "$WORK/$NAME" "$REMOTE/$NAME" || { echo "upload FAILED"; exit 1; }
rclone check "$WORK" "$REMOTE" --include "$NAME" --one-way || { echo "remote verification FAILED"; exit 1; }
echo "uploaded and verified: $REMOTE/$NAME"

# Retention: only touches old backups inside the vps-backups folder.
rclone delete "$REMOTE" --min-age "${KEEP_DAYS}d" --include 'vps-backup-*.tar.gz' || echo "retention cleanup failed (non-fatal)"
echo "BACKUP OK"
