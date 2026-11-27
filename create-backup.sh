#!/usr/bin/env bash
set -euo pipefail
umask 077

set -a
source /etc/restic/env
set +a

source /etc/restic/docker.conf

# Prevent overlapping backup and maintenance jobs
exec 9>/run/lock/restic-backup.lock
flock -x 9

backup() {
    local dump_dir="/var/lib/restic/postgres"

    install -d -m 700 "$dump_dir"

    # Remove temporary SQL dumps on exit
    trap 'rm -f /var/lib/restic/postgres/*.sql' EXIT

    declare -a paths=("$dump_dir")
    declare -a excludes=()
    declare -A skipped_paths=()

    docker info >/dev/null

    # Export PostgreSQL databases
    for container in "${POSTGRES_CONTAINERS[@]}"; do
        echo "[POSTGRES] Exporting $container"

        pgdata=$(docker exec "$container" sh -ec \
            'printf "%s" "${PGDATA:?PGDATA not set}"')

        # Discover the underlying PostgreSQL data mounts
        mounts=$(docker inspect \
            --format '{{json .Mounts}}' "$container")

        sources=$(jq -er --arg p "$pgdata" '
            .[]
            | .Destination as $d
            | select(
                $p == $d
                or ($p | startswith($d + "/"))
                or ($d | startswith($p + "/"))
            )
            | .Source
        ' <<< "$mounts")

        while IFS= read -r path; do
            [[ -z "$path" ]] && continue
            skipped_paths["$path"]=1
            echo "[EXCLUDE] PostgreSQL data: $path"
        done <<< "$sources"

        # Export all databases and global objects
        docker exec "$container" sh -ec '
            user="${POSTGRES_USER:-postgres}"

            if [ -n "${POSTGRES_USER_FILE:-}" ]; then
                user=$(cat "$POSTGRES_USER_FILE")
            fi

            if [ -n "${POSTGRES_PASSWORD_FILE:-}" ]; then
                export PGPASSWORD
                PGPASSWORD=$(cat "$POSTGRES_PASSWORD_FILE")
            elif [ -n "${POSTGRES_PASSWORD:-}" ]; then
                export PGPASSWORD="$POSTGRES_PASSWORD"
            fi

            exec pg_dumpall --no-password -U "$user"
        ' > "$dump_dir/$container.sql"

        test -s "$dump_dir/$container.sql"

        echo "[POSTGRES] Export completed: $container"
    done

    # Discover all Docker volumes
    volumes=$(docker volume ls --format '{{.Name}}')

    while IFS= read -r volume; do
        [[ -z "$volume" ]] && continue

        metadata=$(docker volume inspect "$volume")

        path=$(jq -er '.[0].Mountpoint' <<< "$metadata")
        driver=$(jq -er '.[0].Driver' <<< "$metadata")

        skip=false

        for excluded in "${EXCLUDED_VOLUMES[@]}"; do
            if [[ "$volume" == "$excluded" ]]; then
                skip=true
                break
            fi
        done

        if [[ "$skip" == true ]]; then
            skipped_paths["$path"]=1
            echo "[EXCLUDE] Volume: $volume"
            continue
        fi

        if [[ -n "${skipped_paths[$path]:-}" ]]; then
            echo "[EXCLUDE] Database volume: $volume"
            continue
        fi

        if [[ "$driver" != "local" || ! -d "$path" ]]; then
            echo "[ERROR] Unsupported volume: $volume" >&2
            return 1
        fi

        echo "[INCLUDE] Volume: $volume"
        paths+=("$path")

    done <<< "$volumes"

    # Add host configuration and application directories
    for path in "${HOST_PATHS[@]}"; do
        if [[ -d "$path" ]]; then
            echo "[INCLUDE] Host path: $path"
            paths+=("$path")
        fi
    done

    # Also exclude database and socket data from host paths
    for path in "${!skipped_paths[@]}"; do
        excludes+=(--exclude "$path")
    done

    echo "[RESTIC] Starting backup"

    restic backup \
        --tag docker \
        --exclude-file /etc/restic/excludes \
        "${excludes[@]}" \
        "${paths[@]}"

    echo "[RESTIC] Backup completed successfully"
}

maintenance() {
    restic check

    restic forget \
        --tag docker \
        --group-by host,tags \
        --keep-daily 7 \
        --keep-weekly 4 \
        --keep-monthly 12 \
        --keep-yearly 3 \
        --prune

    restic check --read-data-subset=5%
}

case "${1:-backup}" in
    backup)
        backup
        ;;
    maintenance)
        maintenance
        ;;
    *)
        echo "Unknown operation" >&2
        exit 1
        ;;
esac