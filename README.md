# Restic backup system

Root-run backups for a Linux host with Docker and systemd. Exports configured
PostgreSQL containers with `pg_dumpall`, then backs up the dumps, Docker volumes,
and configured host directories with Restic. PostgreSQL data mounts and explicitly
excluded volumes are skipped. Temporary SQL dumps are removed when the script exits.

## Setup

Requires Bash 4+, Docker, Restic, `jq`, `curl`, and `flock`. Selected PostgreSQL
containers must expose `PGDATA` and provide `pg_dumpall`.

From this directory, install the files on the target Linux host:

```sh
sudo install -d -o root -g root -m 700 /etc/restic
sudo install -o root -g root -m 600 env betterstack.env docker.conf excludes /etc/restic/
sudo install -o root -g root -m 700 create-backup.sh notify.sh /etc/restic/
sudo install -o root -g root -m 644 restic-backup.service restic-backup.timer /etc/systemd/system/
```

Configure the installed files before starting a backup:

| File under `/etc/restic/` | Configuration                                                                                                      |
| ------------------------- | ------------------------------------------------------------------------------------------------------------------ |
| `env`                     | Repository URL, AWS credentials and region, password-file path, and cache directory.                               |
| `password`                | Create this file with the repository password; use owner `root:root` and mode `600`.                               |
| `betterstack.env`         | Set `HEARTBEAT_URL` to your Better Stack heartbeat URL.                                                            |
| `docker.conf`             | Set `POSTGRES_CONTAINERS`, `EXCLUDED_VOLUMES`, and `HOST_PATHS`. Replace `...` entries; use `()` for empty arrays. |
| `excludes`                | Adjust Restic exclusion patterns. Credential and password files are already excluded.                              |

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
sudo systemctl enable --now restic-backup.timer
```

The timer runs daily at **02:00 in the host's timezone** and catches up after missed
runs. The service reports success or failure to Better Stack through `notify.sh`.

Inspect logs and the next scheduled run:

```sh
sudo journalctl -u restic-backup.service -n 100 --no-pager
systemctl list-timers restic-backup.timer
```

## Maintenance

Maintenance is manual; the supplied timer schedules backups only:

```sh
sudo /etc/restic/create-backup.sh maintenance
```

This checks the repository, applies retention to snapshots tagged `docker`
(7 daily, 4 weekly, 12 monthly, and 3 yearly, grouped by host and tags), prunes
expired data, and checks a 5% data subset. Backup and maintenance jobs share a lock
to prevent overlapping runs.
