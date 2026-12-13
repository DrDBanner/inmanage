# Run INmanage in your own Docker runtime

[Docker setup overview](./docker_inmanage.md)

Use this guide if you maintain your own PHP and web server image and want INmanage to manage the Invoice Ninja release files. You supply the runtime, the database, the queue workers, and the Invoice Ninja scheduler. INmanage installs and updates the app in a directory that persists across container replacements.

## 1. Mount the application and backup directories

Mount a writable volume at a parent directory such as `/srv/invoice`. Put the app in a subdirectory so INmanage can move that directory and its previous releases within the volume during updates and rollbacks.

```text
/srv/invoice/                      # Writable mount shared with the app services
├── .inmanage/                     # CLI config, provision file, and history
└── invoiceninja/                  # Release directory managed by INmanage
    ├── .env                       # Live app settings
    ├── public/                    # Document root for your web service
    └── storage/                   # Persistent Invoice Ninja files
/backups/                          # Separate persistent mount for backup bundles
```

Point the web service to `/srv/invoice/invoiceninja/public`. Arrange for the web service, queue workers, and scheduler to use the same release files and live app settings. Configure the database and make it reachable from the runtime. Include INmanage and its CLI dependencies in your runtime. [CLI prerequisites](../../readme.md#things-you-need) · [Install the CLI](../index.md#install-cli)

## 2. Point INmanage to the application

Open a shell inside the runtime as the account that manages the app files. Check that the account can write to both mounts.

```bash
cd /srv/invoice
id
test -w /srv/invoice && test -w /backups && echo "Both mounts are writable"
```

If the confirmation is missing, check the volume ownership and mount permissions before continuing. Run `inm` here to [create the CLI config](../index.md#first-run-cli) on first use. Check these values in `.inmanage/.env.inmanage` and replace `www-data` with the account shown by `id`.

```dotenv
INM_EXEC_USER=www-data
INM_PATH_BASE_DIR=/srv/invoice
INM_PATH_APP_DIR=./invoiceninja
INM_BACKUP_DIR=/backups
```

If Invoice Ninja is already running at this path, continue to [Verify and back up the application](#4-verify-and-back-up-the-application).

## 3. Provision a new installation

Use an empty application target and database for this step. Create the provision file.

```bash
cd /srv/invoice
inm spawn provision-file
```

Fill in the app URL, database settings, and initial user credentials in `.inmanage/.env.provision`. Run the following when you manage scheduling separately, then start the app services. [Provisioned install settings](../index.md#provisioned-install-default)

```bash
inm core install --provision --force --no-cron-install
```

## 4. Verify and back up the application

Sign in through the published URL. For database access, configure [a MySQL client file](../index.md#mysql-client-config-mycnf-inmanage) or set `INM_DB_FORCE_READ_PW_ENABLE=Y` in `.inmanage/.env.inmanage` to read the password from the app's `.env`.

```bash
inm core health --checks=DB
```

Once the database check passes, create a full backup. This includes the release files because INmanage manages the application directory.

```bash
inm core backup
```

Verify the checksum and confirm the archive includes the database dump, `.env`, and the files you expect to recover. Copy the bundle and its checksum off the Docker host. Rehearse a [restore](../index.md#restore-invoice-ninja) with separate mounts, a separate database, and a test URL.

## Operate the custom runtime

- **Backups and heartbeat.** Schedule INmanage on the Docker host and run it inside the runtime with the same account and working directory used above. Use an external HTTP check to detect a Docker host outage. [Unattended backup credentials](../index.md#automated-backups) · [Heartbeat settings](../index.md#heartbeat-notifications-inmanage)
- **Invoice Ninja updates.** Follow the [INmanage update flow](../index.md#update-invoice-ninja) for release files in the mounted directory. Verify the app, queue workers, and scheduler after the update.
- **PHP, system, and CLI updates.** Rebuild the runtime image when its dependencies or bundled INmanage version change. Keep the app and backup mounts when you recreate the container.
