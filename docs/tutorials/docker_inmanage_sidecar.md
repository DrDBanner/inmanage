# Run INmanage as a Docker sidecar

[Docker setup overview](./docker_inmanage.md)

Use this guide for a new or existing official Invoice Ninja stack. You will start Invoice Ninja, add a container that runs INmanage jobs on demand, and verify that you can recover your data. Use Docker Compose v2 on a Linux host for these examples.

```mermaid
flowchart LR
    Browser["Browser or external monitor"] --> Entry["Published HTTP endpoint"]
    Entry --> App["Invoice Ninja app"]
    App --> DB[("MySQL")]
    App --> Redis[("Redis")]
    App --> Storage[("App storage volume")]
    Host["Docker host scheduler"] --> Sidecar["INmanage sidecar"]
    Sidecar --> DB
    Sidecar --> Storage
    Sidecar --> Env["Project .env (read-only)"]
    Sidecar --> Backup["Host backup directory"]
```

**Already running Invoice Ninja?** Open your Compose project directory and [start at step 2](#2-add-the-inmanage-sidecar). For a new installation, [start at step 1](#1-start-the-official-stack).

## Project layout

Run the guide commands from the directory containing the upstream Compose file. This is what the sidecar project will look like after setup.

```text
debian/ or octane/                 # Compose project directory
├── docker-compose.yml            # Upstream app, gateway where needed, MySQL and Redis
├── .env                          # App settings and Compose variables, including secrets
├── nginx/                        # Upstream vhost and FastCGI config for Debian
├── compose.inmanage.yml          # Adds the INmanage sidecar to the upstream services
├── inmanage-sidecar/
│   ├── Dockerfile                # Builds the CLI and its tools
│   └── inmanage-cli/             # INmanage checkout used by the build
├── inmanage-ops/
│   └── .inmanage/
│       └── .env.inmanage         # Sidecar settings, including health and heartbeat
└── inmanage-backups/             # Bundles and checksums, also accessible from the host
```

`app_storage` and the database volume are managed by Docker. They persist when a container is recreated. The `inmanage-backups` directory lives on the host so you can copy completed archives offsite. Keep both environment files when moving the project and restrict access to the app settings and backup bundles.

## 1. Start the official stack

For a new installation, run one of these two blocks. Choose Debian if you want Nginx with PHP-FPM, or Octane if you want Invoice Ninja's FrankenPHP stack.

```bash
# Debian with Nginx and PHP-FPM
git clone --branch debian --single-branch https://github.com/invoiceninja/dockerfiles.git dockerfiles-debian
cd dockerfiles-debian/debian
```

```bash
# Octane with FrankenPHP
git clone --branch octane --single-branch https://github.com/invoiceninja/dockerfiles.git dockerfiles-octane
cd dockerfiles-octane/octane
```

Edit the project's `.env` before first startup.

- Set `TAG` to a published image tag and `APP_URL` to the URL users will open. If you change the published port or configure a TLS reverse proxy, include the correct scheme and port in that URL.
- Generate `APP_KEY` using the upstream instructions for the chosen image. Preserve the same key when moving or restoring existing data.
- Set the database and initial user credentials. The upstream example uses `DB_HOST=mysql`. Set `IN_USER_EMAIL` and `IN_PASSWORD` for the first account.

With the upstream production configuration, the image runs migrations and sets up the first account on a fresh database. Use the upstream image instructions for key generation, proxy setup, and initial login. [Debian image](https://hub.docker.com/r/invoiceninja/invoiceninja-debian) · [Octane image](https://hub.docker.com/r/invoiceninja/invoiceninja-octane)

```bash
docker compose pull
docker compose up -d --wait
docker compose ps
```

Open your `APP_URL` and sign in with the initial account. Check the published HTTP endpoint by appending `/health` to that URL. Once both work, [add the sidecar](#2-add-the-inmanage-sidecar).

## 2. Add the INmanage sidecar

`/app` is the sidecar's view of the app data. Compose mounts the effective application settings and the existing `app_storage` volume there read-only. If your deployment supplies settings through Compose overrides or secrets, mount a protected dotenv file containing the effective settings at `/app/.env`.

### Get the CLI source

Create the build context in the Compose project.

```bash
mkdir -p inmanage-sidecar
git clone --depth 1 https://github.com/DrDBanner/inmanage.git inmanage-sidecar/inmanage-cli
```

### Configure the sidecar service

Save this as `inmanage-sidecar/Dockerfile`.

```Dockerfile
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl git sudo rsync jq zip unzip php-cli composer mariadb-client \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --non-unique --gid 999 ninja \
    && useradd --uid 999 --gid 999 --home-dir /ops --shell /bin/bash ninja
COPY inmanage-cli/ /opt/inmanage/
RUN chmod -R a+rX /opt/inmanage \
    && ln -s /opt/inmanage/inmanage.sh /usr/local/bin/inm
ENV HOME=/ops
WORKDIR /ops
```

Save this as `compose.inmanage.yml`.

```yaml
services:
  inmanage:
    build: ./inmanage-sidecar
    profiles: [ops]
    user: "${INM_UID:-33}:${INM_GID:-33}"
    environment:
      INM_SPINNER: "off"
    volumes:
      - ./.env:/app/.env:ro
      - app_storage:/app/storage:ro
      - ./inmanage-ops:/ops
      - ./inmanage-backups:/backups
```

### Prepare the host directories

Use the UID and GID that can read the application data. The stock Debian image uses `www-data` (33:33). For stock Octane, set `INM_UID=999` and `INM_GID=999` in the Compose project's `.env` and use `ninja` for `INM_EXEC_USER` below.

On a Linux host, create the state and backup directories and give the INmanage user read access to the project `.env`. These commands use Debian's 33:33. For Octane use 999 in place of 33.

```bash
sudo install -d -m 0750 -o 33 -g 33 inmanage-ops inmanage-ops/.inmanage inmanage-backups
sudo chgrp 33 .env
chmod 0640 .env
```

Save the following as `inmanage-ops/.inmanage/.env.inmanage`. Use a privileged editor if your host user cannot write to the directory.

```dotenv
INM_EXEC_USER=www-data
INM_PATH_BASE_DIR=/ops
INM_PATH_APP_DIR=/app
INM_PATH_APP_ENV_FILE=/app/.env
INM_BACKUP_DIR=/backups
INM_BACKUP_RETENTION=7
INM_DB_FORCE_READ_PW_ENABLE=Y
INM_HEALTH_CHECK_INCLUDE=DB
INM_UPDATE_CHECK_ENABLE=false
```

Give the INmanage user ownership of the file so the CLI can add defaults. Use 999:999 for Octane.

```bash
sudo chown 33:33 inmanage-ops/.inmanage/.env.inmanage
sudo chmod 0600 inmanage-ops/.inmanage/.env.inmanage
```

### Build and check the sidecar

Keep any existing Compose overrides in the same `-f` order and append `compose.inmanage.yml`.

```bash
docker compose -f docker-compose.yml -f compose.inmanage.yml build inmanage
docker compose -f docker-compose.yml -f compose.inmanage.yml \
  run --rm -T --no-deps inmanage inm core health --checks=DB
```

`run` starts a temporary sidecar on the Compose network. `--rm` removes it after the check and `--no-deps` leaves the running app and database services in place. When the check reports a successful database connection, [create your first backup](#3-backups-in-docker). If it fails, check `DB_HOST`, credentials, and network access. For TLS verification, configure the client to trust the database certificate and ensure the certificate is valid for `DB_HOST`. [MariaDB zero-configuration TLS](https://mariadb.com/docs/server/security/encryption/data-in-transit-encryption/zero-configuration-ssl)

## 3. Backups in Docker

Run your first backup manually. It includes the SQL dump, effective `.env`, persistent storage, and any uploads you mount at `/app/public/uploads`. If you store uploads outside `app_storage`, mount that live directory read-only for the backup. Keep the Compose files, image tags, and any separate data such as Caddy state or object storage with your recovery materials.

```bash
docker compose -f docker-compose.yml -f compose.inmanage.yml \
  run --rm -T --no-deps inmanage inm core backup --include-app=false
```

### Verify and copy the bundle

On the Docker host, use the bundle name printed by INmanage in place of `your-bundle.tar.gz`. The directory permissions from the setup step may require `sudo` for these checks.

```bash
sudo sh -c 'cd inmanage-backups && sha256sum -c "$1"' sh your-bundle.tar.gz.sha256
sudo tar -tzf inmanage-backups/your-bundle.tar.gz
```

Check that the archive lists `db.sql`, `.env`, and the files you expect to recover. Review any skipped paths in the backup output. Copy each finished bundle and its checksum to protected offsite storage. The host directory can be used with the [remote-pull template](../index.md#offsite-backups).

## 4. Restore into a separate project

Rehearse recovery in a new project directory with its own published port, network and volumes. Use the same image version as the backup. Set up the [sidecar files](#2-add-the-inmanage-sidecar) and [host directories](#prepare-the-host-directories) in that project. Pick a Compose project name such as `invoice-restore` that is distinct from your live project and use it throughout.

### Prepare the empty target

Run the remaining restore commands from the new project directory. Check for explicit volume names, external volumes, and host bind mounts that could still point to live data. Give the restore project its own storage and database before starting the data services.

```bash
docker compose -p invoice-restore up -d --wait mysql redis
```

INmanage restores the bundle's `.env` before it imports SQL. Check that the database settings in that file point to the empty target database. With the upstream `DB_HOST=mysql`, the restore sidecar should resolve `mysql` on the separate project's network.

Put the verified bundle in the target project's `inmanage-backups` and make it readable by the sidecar user. Create a writable workspace for the restored `.env`. Use 999 in place of 33 for Octane in the restore commands.

```bash
sudo install -d -m 0750 -o 33 -g 33 inmanage-restore
```

Save this as `compose.restore.yml`. Its `!override` tag replaces the backup sidecar's mounts and requires Docker Compose 2.24.4 or newer. For a separate uploads volume, add a writable mount at `/app/public/uploads`. Keep any database client configuration the sidecar needs. [Compose merge rules](https://docs.docker.com/reference/compose-file/merge/#replace-value)

```yaml
services:
  inmanage:
    volumes: !override
      - ./inmanage-restore:/app
      - app_storage:/app/storage
      - ./inmanage-ops:/ops
      - ./inmanage-backups:/backups
```

### Import the backup

Build the sidecar for this project and set the owner of the empty storage volume. Then import the backup. The command skips the pre-import backup and purge because the target database is empty.

```bash
docker compose -p invoice-restore -f docker-compose.yml -f compose.inmanage.yml -f compose.restore.yml build inmanage
docker compose -p invoice-restore -f docker-compose.yml -f compose.inmanage.yml -f compose.restore.yml \
  run --rm -T --no-deps --user 0:0 inmanage chown 33:33 /app/storage
docker compose -p invoice-restore -f docker-compose.yml -f compose.inmanage.yml -f compose.restore.yml \
  run --rm -T --no-deps inmanage inm core restore \
  --file=/backups/your-bundle.tar.gz --include-app=false \
  --autofill-missing=0 --pre-backup=false --purge=false --force
```

### Verify the recovered instance

Use `inmanage-restore/.env` as the basis for the restore project's `.env`. Keep the original `APP_KEY` and the target database settings. Set the test `APP_URL` and published port. Point mail and external integrations to test services before starting the app.

```bash
docker compose -p invoice-restore up -d --wait
```

Sign in at the test URL. Open an invoice you recognize and download an attachment. This checks both the database import and file recovery.

**Return to your live Compose project directory** before configuring scheduled jobs or updating the live stack.

## Health and heartbeat

Choose the runner based on which failures it should detect.

| Runner | What it can check |
| --- | --- |
| One-shot sidecar started by the Docker host | The database and the internal HTTP endpoint. The job needs the host and Docker to start. |
| Native monitor on the Docker host | The published HTTP endpoint while the host is running, including when Compose cannot start the sidecar. |
| Independent monitoring system | The published endpoint from outside the Docker host. It can detect that the application is unreachable even when the Docker host or its VM is down. |

The sidecar setup checks only `DB` until you configure an HTTP endpoint. To check both the database and app from the sidecar, set these values in `inmanage-ops/.inmanage/.env.inmanage`.

```dotenv
INM_HEALTH_HTTP_URL=http://nginx/health
INM_HEALTH_HTTP_TIMEOUT_SECONDS=10
INM_HEALTH_CHECK_INCLUDE=DB,HTTP
INM_NOTIFY_HEARTBEAT_CHECK_INCLUDE=DB,HTTP
```

Use `http://app/health` for the Octane sidecar. The `WEB` check looks for Nginx or Apache, so use `HTTP` to probe FrankenPHP. The endpoint must return a direct HTTP 2xx response. Redirects, HTTP errors, failed TLS verification and timeouts cause the check to fail. Check the state of the app, workers and scheduler with `docker compose ps`.

On a host or independent machine with INmanage installed, set `INM_HEALTH_HTTP_URL` to the published endpoint, such as `https://billing.example.com/health`. Schedule `inm core health --checks=HTTP --notify-heartbeat` there and configure a mail relay or webhook that the runner can still reach during an outage.

For email reports, the sidecar reads the effective `MAIL_*` SMTP settings from the mounted `.env`. Configure notifications in `inmanage-ops/.inmanage/.env.inmanage` using [Heartbeat notifications](../index.md#heartbeat-notifications-inmanage). For example:

```dotenv
INM_NOTIFY_ENABLE=true
INM_NOTIFY_TARGETS_LIST=email
INM_NOTIFY_EMAIL_TO_LIST=ops@example.com
INM_NOTIFY_HEARTBEAT_ENABLE=true
INM_NOTIFY_HEARTBEAT_LEVEL=WARN
```

Verify that the test message arrives. Set `INM_NOTIFY_HEARTBEAT_LEVEL=OK` for a report on every run, including healthy runs.

```bash
docker compose -f docker-compose.yml -f compose.inmanage.yml \
  run --rm -T --no-deps inmanage inm core health --checks=DB,HTTP --notify-test
docker compose -f docker-compose.yml -f compose.inmanage.yml \
  run --rm -T --no-deps inmanage inm core health --notify-heartbeat
```

## Schedule from the Docker host

After a manual backup and [heartbeat test](#health-and-heartbeat) succeed, add the jobs to the Docker host's crontab. The schedule uses the host's timezone.

```cron
0 2 * * * cd /absolute/path/to/your-compose-project && /usr/bin/docker compose -f docker-compose.yml -f compose.inmanage.yml run --rm -T --no-deps inmanage inm core backup --include-app=false >> /absolute/path/to/inmanage-backup.log 2>&1
0 6 * * * cd /absolute/path/to/your-compose-project && /usr/bin/docker compose -f docker-compose.yml -f compose.inmanage.yml run --rm -T --no-deps inmanage inm core health --notify-heartbeat >> /absolute/path/to/inmanage-heartbeat.log 2>&1
```

Replace the example paths and include any Compose overrides your setup uses. `-T` lets the jobs run without a terminal. The official stack already schedules Invoice Ninja's own tasks. Backup hooks run with the INmanage backup action. Use your deployment process for hooks around image upgrades. [INmanage hooks](../index.md#hooks-cli-prepost)

## Update Invoice Ninja

[Verify a backup](#verify-and-copy-the-bundle), then change `TAG` in the upstream `.env` to the desired release.

### Debian

```bash
docker compose pull app
docker compose up -d --wait app nginx
```

### Octane

Pull and recreate `app`, `app-worker`, and `app-scheduler` together. They each load code from their image. [Octane Compose file](https://github.com/invoiceninja/dockerfiles/blob/octane/octane/docker-compose.yml)

```bash
docker compose pull app app-worker app-scheduler
docker compose up -d --wait app app-worker app-scheduler
```

### Verify the upgrade

Check Compose health and the version in the running app container.

```bash
docker compose ps
docker compose exec -T app cat VERSION.txt
```

For the official Octane stack, check every container that runs Invoice Ninja.

```bash
docker compose images app app-worker app-scheduler
```

Expect the same new image ID for the app, both worker replicas and the scheduler. If they differ, check the selected tag and recreate the affected services. A [derived app image](./docker_inmanage_derived.md#update-the-images) has its own image ID.

The stock worker and scheduler health checks look for running processes. For a functional check after an upgrade, confirm that a queued task finishes in a test instance. The [INmanage queue hook](./custom_health_checks.md#monitor-an-artisan-queue) runs Laravel's [queue monitor](https://laravel.com/docs/12.x/queues#monitoring-your-queues) to check the backlog. A single queue count cannot tell you whether jobs are moving.

Keep the previous image tag and its matching backup for rollback. If migrations changed the data, restore a database and volumes that match the target image version. `inm core update`, `install`, and app-directory rollbacks replace a local application tree. The official images manage that tree and recreate their containers from the image. [Debian image startup](https://github.com/invoiceninja/dockerfiles/blob/debian/debian/scripts/init.sh) · [Octane image startup](https://github.com/invoiceninja/dockerfiles/blob/octane/octane/scripts/init.sh)

## Update INmanage

For the sidecar setup, update the CLI checkout and rebuild its image. The host-mounted config and backups persist.

```bash
git -C inmanage-sidecar/inmanage-cli pull --ff-only
docker compose -f docker-compose.yml -f compose.inmanage.yml build --pull inmanage
docker compose -f docker-compose.yml -f compose.inmanage.yml \
  run --rm -T --no-deps inmanage inm self version
```

Use Compose and upstream releases to track the application image version. The backup sidecar mounts data and settings, so it has no local application version for `inm core versions` to report.

## Run Artisan in the Octane container

For Artisan, use the app container with the image's FrankenPHP CLI. For example:

```bash
docker compose exec -T app frankenphp php-cli artisan --version
```
