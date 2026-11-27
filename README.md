# Restic backup system

Root-run backups for a Linux host with Docker and systemd. Exports configured
PostgreSQL containers with `pg_dumpall`, then backs up the dumps, Docker volumes,
and configured host directories with Restic. PostgreSQL data mounts and explicitly
excluded volumes are skipped. Temporary SQL dumps are removed when the script exits.
Separate systemd timers schedule daily backups and weekly repository maintenance.

## Setup

Requires Bash 4+, Docker, Restic, `jq`, `curl`, and `flock`. Selected PostgreSQL
containers must expose `PGDATA` and provide `pg_dumpall`.

From this directory, install the files on the target Linux host:

```sh
sudo install -d -o root -g root -m 700 /etc/restic
sudo install -o root -g root -m 600 env betterstack.env betterstack-maintenance.env docker.conf excludes /etc/restic/
sudo install -o root -g root -m 700 create-backup.sh maintenance.sh notify.sh /etc/restic/
sudo install -o root -g root -m 644 restic-backup.service restic-backup.timer \
  restic-maintenance.service restic-maintenance.timer /etc/systemd/system/
```

Configure the installed files before starting a backup:

| File under `/etc/restic/` | Configuration |
| --- | --- |
| `env` | Repository URL, AWS credentials and region, password-file path, and cache directory. Optionally set `BACKUP_HOST` for maintenance; it defaults to the current hostname. |
| `password` | Create this file with the repository password; use owner `root:root` and mode `600`. |
| `betterstack.env` | Set `HEARTBEAT_URL` to your backup heartbeat URL. |
| `betterstack-maintenance.env` | Set `HEARTBEAT_URL` to your separate maintenance heartbeat URL. |
| `docker.conf` | Set `POSTGRES_CONTAINERS`, `EXCLUDED_VOLUMES`, and `HOST_PATHS`. Replace `...` entries; use `()` for empty arrays. |
| `excludes` | Adjust Restic exclusion patterns. Credential, password, and both heartbeat files are already excluded. |

Keep real credentials in the installed configuration. Preserve the existing
password when connecting to an existing repository. For a **new repository only**,
initialize it after configuration:

```sh
sudo bash -c 'set -a; source /etc/restic/env; set +a; restic init'
```

## Run

```sh
sudo systemctl daemon-reload
sudo systemctl start restic-backup.service
sudo /etc/restic/maintenance.sh --dry-run
sudo systemctl enable --now restic-backup.timer restic-maintenance.timer
```

Backups run daily at **02:00**; maintenance runs on **Sundays at 05:00**, in the
host's timezone. Both timers catch up after missed runs. Both services report
success or failure to their respective Better Stack heartbeats through `notify.sh`.

Inspect logs and the next scheduled run:

```sh
sudo journalctl -u restic-backup.service -u restic-maintenance.service -n 100 --no-pager
systemctl list-timers restic-backup.timer restic-maintenance.timer
```

## Maintenance

Preview retention without modifying snapshots:

```sh
sudo /etc/restic/maintenance.sh --dry-run
```

Run full maintenance immediately, including its heartbeat notification:

```sh
sudo systemctl start restic-maintenance.service
```

Maintenance checks the repository and retains 7 daily, 4 weekly, 12 monthly, and
3 yearly snapshots for the selected host, across all tags. Snapshots tagged `keep`
are also retained. It removes expired snapshots, prunes unused data, and reads all
remaining repository data for an integrity check. It fails if the selected host has
no snapshots. Backup and maintenance jobs share a lock to prevent overlapping runs.
