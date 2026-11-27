#!/usr/bin/env bash
set -euo pipefail
umask 077

# Load Restic and S3 credentials
set -a
source /etc/restic/env
set +a

# Use the same lock as the daily backup
exec 9>/run/lock/restic-backup.lock
flock -x 9

BACKUP_HOST="${BACKUP_HOST:-$(hostname)}"

RETENTION=(
    --host "$BACKUP_HOST"
    --group-by host
    --keep-daily 7
    --keep-weekly 4
    --keep-monthly 12
    --keep-yearly 3
    --keep-tag keep
)

echo "[MAINTENANCE] Started: $(date -Is)"
echo "[MAINTENANCE] Host: $BACKUP_HOST"

# Ensure snapshots exist for the selected host
if ! restic snapshots --host "$BACKUP_HOST" --json \
    | jq -e 'length > 0' >/dev/null; then
    echo "[MAINTENANCE] No snapshots found or listing failed" >&2
    exit 1
fi

# Preview retention without deleting anything
if [[ "${1:-}" == "--dry-run" ]]; then
    echo "[MAINTENANCE] Previewing retention policy"
    restic forget "${RETENTION[@]}" --dry-run
    exit 0
fi

# Step 1: Verify repository structure
echo "[MAINTENANCE] Checking repository"
restic check

# Step 2: Remove outdated snapshots
echo "[MAINTENANCE] Applying retention policy"
restic forget "${RETENTION[@]}"

# Step 3: Reclaim unused storage
echo "[MAINTENANCE] Pruning unused data"
restic prune

# Step 4: Verify all remaining repository data
echo "[MAINTENANCE] Performing full integrity check"
restic check --read-data

# Display remaining snapshots
echo "[MAINTENANCE] Remaining snapshots"
restic snapshots

# Display repository storage usage
echo "[MAINTENANCE] Repository statistics"
restic stats --mode raw-data

echo "[MAINTENANCE] Completed successfully: $(date -Is)"