# Add INmanage to a derived Docker image

[Docker setup overview](./docker_inmanage.md)

Use this guide if you already run an official Debian or Octane Compose stack and want INmanage available inside the app container. You will build an image with the CLI, connect it to your app settings, and run a backup from the app container. Compose continues to deploy the Invoice Ninja releases.

Run the host commands in the directory containing your `docker-compose.yml`. Confirm that you can sign in to Invoice Ninja before changing the stack.

```text
debian/ or octane/                # Existing Compose project
├── docker-compose.yml            # Upstream app and data services
├── .env                          # App settings and Compose variables
├── compose.derived.yml           # Builds the replacement app image
├── inmanage-image/
│   ├── Dockerfile.derived        # Adds the CLI to the official app image
│   └── inmanage-cli/             # CLI source copied into the image
├── inmanage-ops/
│   └── .inmanage/
│       └── .env.inmanage         # CLI settings and application paths
└── inmanage-backups/             # Backup bundles and checksums on the host
```

## 1. Add INmanage to the build

```bash
mkdir -p inmanage-image
git clone --depth 1 https://github.com/DrDBanner/inmanage.git inmanage-image/inmanage-cli
```

Save this as `inmanage-image/Dockerfile.derived`. The image inherits Invoice Ninja's entrypoint and PHP runtime.

```Dockerfile
ARG BASE_IMAGE
FROM ${BASE_IMAGE}
ARG BASE_USER=root
USER root
COPY --from=composer/composer:2-bin /composer /usr/local/bin/composer
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl git sudo rsync jq zip unzip mariadb-client \
    && rm -rf /var/lib/apt/lists/*
COPY inmanage-cli/ /opt/inmanage/
RUN chmod -R a+rX /opt/inmanage \
    && ln -s /opt/inmanage/inmanage.sh /usr/local/bin/inm
USER ${BASE_USER}
```

Save this as `compose.derived.yml`. Use a project-specific local image name if you build more than one variant on the same host.

```yaml
services:
  app:
    image: invoiceninja-inmanage:local
    build:
      context: ./inmanage-image
      dockerfile: Dockerfile.derived
      args:
        BASE_IMAGE: ${INM_BASE_IMAGE}
        BASE_USER: ${INM_BASE_USER:-root}
    environment:
      INM_SPINNER: "off"
    volumes:
      - ./.env:/ops/app.env:ro
      - ./inmanage-ops:/ops
      - ./inmanage-backups:/backups
```

In the project's `.env`, add `INM_BASE_IMAGE` with the full image name and release tag. Use the same tag as your current `TAG`. Set `INM_BASE_USER` from the table. On Octane, `app-worker` and `app-scheduler` still use the upstream image selected by `TAG`.

| Stack | Base image to tag | `INM_BASE_USER` | CLI user and UID:GID | App directory |
| --- | --- | --- | --- | --- |
| Debian | `invoiceninja/invoiceninja-debian` | `root` | `www-data` (33:33) | `/var/www/html` |
| Octane | `invoiceninja/invoiceninja-octane` | `ninja` | `ninja` (999:999) | `/app` |

## 2. Prepare the CLI settings and backup directory

The CLI reads the project `.env` at `/ops/app.env`. If you supply app settings through Compose overrides or secrets, mount a protected dotenv file with the effective settings there. The app container already has access to its application files and storage.

On a Linux host, create the writable directories and give the CLI user read access to the project `.env`. These commands use Debian's 33:33. For Octane use 999 in place of 33.

```bash
sudo install -d -m 0750 -o 33 -g 33 inmanage-ops inmanage-ops/.inmanage inmanage-backups
sudo chgrp 33 .env
chmod 0640 .env
```

Save this as `inmanage-ops/.inmanage/.env.inmanage`. For Octane change `INM_EXEC_USER` to `ninja` and `INM_PATH_APP_DIR` to `/app`. Use a privileged editor if your host user cannot write to the directory.

```dotenv
INM_EXEC_USER=www-data
INM_PATH_BASE_DIR=/ops
INM_PATH_APP_DIR=/var/www/html
INM_PATH_APP_ENV_FILE=/ops/app.env
INM_BACKUP_DIR=/backups
INM_BACKUP_RETENTION=7
INM_DB_FORCE_READ_PW_ENABLE=Y
INM_HEALTH_CHECK_INCLUDE=DB
INM_UPDATE_CHECK_ENABLE=false
```

Give the CLI user ownership of its config. For Octane use 999:999.

```bash
sudo chown 33:33 inmanage-ops/.inmanage/.env.inmanage
sudo chmod 0600 inmanage-ops/.inmanage/.env.inmanage
```

## 3. Start the derived image and back up your data

Keep any existing Compose overrides in their usual order and append `compose.derived.yml`. Use `--user ninja` in the `exec` commands on Octane.

```bash
docker compose -f docker-compose.yml -f compose.derived.yml build --pull app
docker compose -f docker-compose.yml -f compose.derived.yml up -d --wait
docker compose -f docker-compose.yml -f compose.derived.yml \
  exec -T --user www-data --workdir /ops app inm core health --checks=DB
```

Sign in to Invoice Ninja. Once the database check passes, create your first backup.

```bash
docker compose -f docker-compose.yml -f compose.derived.yml \
  exec -T --user www-data --workdir /ops app inm core backup --include-app=false
```

### Verify the backup on the host

Replace `your-bundle.tar.gz` with the filename printed by INmanage.

```bash
sudo sh -c 'cd inmanage-backups && sha256sum -c "$1"' sh your-bundle.tar.gz.sha256
sudo tar -tzf inmanage-backups/your-bundle.tar.gz
```

Expect `OK` from the checksum check. Look for `db.sql`, `.env`, and a familiar file under `storage/`. Copy the bundle, checksum, Compose files and matching image tag offsite.

For a recovery drill, [create a separate restore project](./docker_inmanage_sidecar.md#4-restore-into-a-separate-project). That project uses a temporary sidecar because `exec` requires a running app container and the app should stay stopped during the import.

## Operate the derived image

### Schedule backups and heartbeat

The host can schedule the backup command from step 3 while the app container is running. To monitor the app from inside the container, add these settings to `inmanage-ops/.inmanage/.env.inmanage`. For Octane use `http://app/health`.

```dotenv
INM_HEALTH_HTTP_URL=http://nginx/health
INM_NOTIFY_HEARTBEAT_CHECK_INCLUDE=DB,HTTP
```

[Configure notifications](../index.md#heartbeat-notifications-inmanage), then test delivery. Use `--user ninja` for Octane.

```bash
docker compose -f docker-compose.yml -f compose.derived.yml \
  exec -T --user www-data --workdir /ops app inm core health --checks=DB,HTTP --notify-test
```

Once the message arrives, replace `--checks=DB,HTTP --notify-test` with `--notify-heartbeat` for the scheduled job. A stopped app container cannot run this command. Monitor the published URL from another machine to detect that outage.

### Monitor the queue

The derived image includes the [Artisan queue template](./custom_health_checks.md#monitor-an-artisan-queue). Run this once from the Compose project directory. For Octane use `--user ninja`.

```bash
docker compose -f docker-compose.yml -f compose.derived.yml \
  exec -T --user www-data --workdir /ops app sh -ec '
    mkdir -p .inmanage/hooks/health.d
    cp -n /opt/inmanage/templates/queue.sh .inmanage/hooks/health.d/queue.sh
    chmod 750 .inmanage/hooks/health.d/queue.sh
    inm core health --checks=CUSTOM:queue
  '
```

The active copy lives on the host at `inmanage-ops/.inmanage/hooks/health.d/queue.sh` and survives image rebuilds. Adjust the queue and warning threshold there. To include warnings in the scheduled report, set `INM_NOTIFY_HEARTBEAT_CHECK_INCLUDE=DB,HTTP,CUSTOM:queue` and `INM_NOTIFY_HEARTBEAT_LEVEL=WARN` in the host's `inmanage-ops/.inmanage/.env.inmanage`.

### Update the images

On Octane the custom app image has its own ID. Verify that the app reports the intended release and that both workers and the scheduler use the matching upstream tag.

- **Invoice Ninja updates.** Verify a backup, then set the new release tag in both `TAG` and `INM_BASE_IMAGE`. For Octane, run `docker compose -f docker-compose.yml -f compose.derived.yml pull app-worker app-scheduler` to fetch the matching images. Repeat the build and startup commands above. Check the version in the running app with `docker compose -f docker-compose.yml -f compose.derived.yml exec -T app cat VERSION.txt`.
- **INmanage updates.** Update the CLI source with `git -C inmanage-image/inmanage-cli pull --ff-only`, then build and start the derived image again. Check `inm self version` inside the newly started app container.
