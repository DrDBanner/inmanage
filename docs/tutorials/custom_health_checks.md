# Custom health checks

Invoice Ninja can respond to HTTP requests while invoice emails pile up in a queue or an external export service is unavailable. You can check both from INmanage and see the results alongside the built-in checks in your heartbeat.

Choose the task that fits your setup. Each check is a small executable script called a *hook*.

- **I run a queue worker.** [Check the backlog with the bundled script](#monitor-an-artisan-queue). It may already be active.
- **I depend on another service.** [Write a hook for its readiness URL](#write-a-health-hook). You can do this even if Invoice Ninja uses `sync`.
- **I automate new installations.** [Deploy checks during provisioning](#provision-custom-checks-unattended).

## Before you start

On a Linux server or VM, sign in as the application user. INmanage refuses to run health hooks as root. Run the examples from the [project base directory](../index.md#project-layout-inmanage), one level above the Invoice Ninja application. Substitute your own path.

```bash
cd /var/www/billing.example.com
```

Keep your scripts in `.inmanage/hooks/health.d/` so they survive CLI and application updates. If you set [INM_HOOK_DIR](../index.md#hooks-cli-prepost), use its `health.d/` subdirectory throughout this guide.

**Using Docker?** Follow the [derived app image instructions](./docker_inmanage_derived.md#monitor-the-queue) for Artisan. The backup sidecar lacks Artisan. It can run standalone service checks from the host-mounted `inmanage-ops/.inmanage/hooks/health.d/` directory.

## Monitor an Artisan queue

The bundled [queue.sh](../../templates/queue.sh) counts jobs waiting for a worker. It excludes delayed and reserved jobs and creates no test jobs. If Invoice Ninja uses `sync`, it processes jobs during the request and you can skip this section.

### 1. Find out what is already installed

On a fresh installation, `inm core install` tries the queue check for Redis or database connections. A valid count enables it, even if the backlog already warrants a warning. If the probe fails, installation continues without the check. INmanage leaves existing scripts alone.

From the project base directory, check the local file and the setting separately.

```bash
ls -l .inmanage/hooks/health.d/queue.sh
inm env get cli INM_HEALTH_QUEUE_ENABLE
```

- **File exists and setting is `true`** — [verify the result](#4-verify-the-result).
- **File exists and setting is empty or `false`** — [review and enable the local copy](#3-configure-and-enable-the-check).
- **No such file** — continue with step 2. The switch alone cannot install a script.

### 2. Install the missing script

Match the connection and queue name to your worker's startup command. For example, use `database:default` for a database worker on the default queue. The example below uses Redis. Adjust the application directory and queue as needed.

```bash
php invoiceninja/artisan queue:monitor redis:default --json
```

Look for a numeric `pending` field. If it is missing, resolve the Artisan or connection error before continuing. The hook also requires `jq` and `timeout` or `gtimeout`.

Choose the source path for your [CLI installation](../index.md#install-cli).

| CLI installation | Template source |
| --- | --- |
| System | `/usr/local/share/inmanage/templates/queue.sh` |
| User | `${XDG_DATA_HOME:-$HOME/.local/share}/inmanage/templates/queue.sh` |
| Project | `.inmanage/cli/templates/queue.sh` |

The following commands use the system path. Substitute the source path above for a user or project installation.

```bash
mkdir -p .inmanage/hooks/health.d
cp -n /usr/local/share/inmanage/templates/queue.sh .inmanage/hooks/health.d/queue.sh
chmod 750 .inmanage/hooks/health.d/queue.sh
```

### 3. Configure and enable the check

Edit the two settings near the top of `.inmanage/hooks/health.d/queue.sh`. This example warns when 100 or more jobs are waiting.

```bash
queue=redis:default
warn_at=100
```

Include the check in regular health checks and heartbeats that have no explicit list of checks.

```bash
inm env set cli INM_HEALTH_QUEUE_ENABLE=true
```

### 4. Verify the result

Run all local checks and look for the `queue` result. The table assumes `warn_at=100`.

```bash
inm core health --checks=CUSTOM
```

| Result | Meaning |
| --- | --- |
| OK | Fewer than 100 jobs are waiting on the selected queue. |
| WARN | At least 100 jobs are waiting. Check again to see whether the backlog is shrinking. |
| ERR | The hook could not obtain a valid pending count. Check the queue name, connectivity and support for `--json` and `pending`. |

Verify the queue name against the worker's startup command. Laravel can report zero pending jobs for a misspelled queue or a queue with no worker. Even a single job that has been waiting for hours stays below the example threshold. To check processing after deployment, confirm that a known queued task finishes.

If Artisan works in your shell but the hook fails, check `INM_RUNTIME_PHP_BIN` and `INM_INSTALLATION_PATH` in `.inmanage/.env.inmanage`. INmanage passes both settings to the script.

If you only need the queue check and your heartbeat already runs without filters, you are done. Otherwise, [select checks for the heartbeat](#include-checks-in-the-heartbeat).

## Write a health hook

Suppose your invoice export service publishes a readiness URL. You want a warning when the service rate-limits requests and an error when it is unreachable.

```bash
mkdir -p .inmanage/hooks/health.d
```

Save the following as `.inmanage/hooks/health.d/export.sh`. Replace the URL with one reachable from the server running INmanage.

```bash
#!/usr/bin/env bash
status=$(curl --silent --max-time 5 --output /dev/null --write-out '%{http_code}' \
  https://export.example.com/ready) || exit 2
case "$status" in
    2??) exit 0 ;;
    429) exit 1 ;;
    *)   exit 2 ;;
esac
```

Run these commands as the application user.

```bash
chmod +x .inmanage/hooks/health.d/export.sh
inm core health --checks=CUSTOM
```

Each script contributes one result. Exit `0` means OK, `1` means WARN and any other exit means ERR. The example treats rate limiting as a warning. Reports show the filename and exit code. INmanage discards script output. Run the script directly to troubleshoot it.

## Include checks in the heartbeat

Running `inm core health --checks=CUSTOM` tests all enabled local scripts once. To repeat the checks, use a [scheduled heartbeat](../index.md#heartbeat-notifications-inmanage).

| What you want | What to configure |
| --- | --- |
| Add only the queue to the default checks | Set `INM_HEALTH_QUEUE_ENABLE=true` and leave the include list empty. |
| Include your own scripts or use an existing list | Append `CUSTOM` to `INM_NOTIFY_HEARTBEAT_CHECK_INCLUDE`. Keep the other tags you need. |
| Receive warnings as well as errors | Set `INM_NOTIFY_HEARTBEAT_LEVEL=WARN`. |

For example, `DB,HTTP,CUSTOM` selects just the database, configured HTTP endpoint and enabled local scripts. An explicit `--exclude=CUSTOM` skips all hooks. Use `--dry-run` to check selection without running scripts.

### Disable a check

To disable the queue even when `CUSTOM` is selected, run the following command. An empty setting lets `CUSTOM` run the script.

```bash
inm env set cli INM_HEALTH_QUEUE_ENABLE=false
```

To disable another hook, move it out of `health.d/`. Remove `CUSTOM` from your filters if the directory is empty.

## Provision custom checks unattended

For a fresh [provisioned installation](../index.md#provisioned-install-default), choose how to handle the queue in `.inmanage/.env.provision`.

- Leave the defaults to let INmanage probe the queue.
- Set `INM_HEALTH_QUEUE_ENABLE=false` to skip automatic setup.
- To deploy the Redis template for `redis:default` before the worker is available, use the example below.

Configure your notification destination and mail or webhook settings as part of the same deployment.

```dotenv
INM_HEALTH_TEMPLATES=queue
INM_NOTIFY_ENABLE=true
INM_NOTIFY_HEARTBEAT_ENABLE=true
INM_NOTIFY_HEARTBEAT_CHECK_INCLUDE=DB,CUSTOM
INM_NOTIFY_HEARTBEAT_LEVEL=WARN
```

Include `heartbeat` when choosing cron jobs, or schedule `inm core health --notify-heartbeat` externally. The include list selects the checks for that report. Add any other checks you need.

During `inm core install --provision`, the installer copies the bundled template into the project's hooks directory before deploying Invoice Ninja. It keeps existing executable copies, including local edits. An unknown template or unusable destination stops provisioning. The template setting applies only during provisioning.

For a database worker, have your deployment automation place a copy of `queue.sh` with `queue=database:default` in `.inmanage/hooks/health.d/` before installation. Give the application user execute permission. Omit `INM_HEALTH_TEMPLATES` when you supply the script yourself. For synchronous processing, skip the queue check entirely.

For your own scripts, deploy executable files into `.inmanage/hooks/health.d/` as the application user before installation. Include `CUSTOM` in the heartbeat list. For example, an automation task can place a site-specific `export.sh` there alongside the bundled queue check. After startup, run `inm core health --checks=CUSTOM` as that user to verify the configured services.

## Maintain and troubleshoot hooks

CLI updates refresh the bundled templates and preserve your local copies. Review template changes before adopting them. Keep any external hooks directory outside the replaceable Invoice Ninja release and the CLI installation. INmanage rejects hooks inside its own installation.

Install the commands your scripts need and make sure the cron user can find them.

- Only trusted users should have write access. Scripts run sequentially as the CLI user with its environment. Root execution is refused.
- Use executable regular files such as `export.sh` with a shebang. Missing checks, symbolic links and non-executable scripts report ERR.
- Each check requires `timeout` or `gtimeout` and gets 10 seconds, followed by a two-second grace period before forced termination.
- For `export.sh`, the hook environment contains `INM_HOOK_STAGE=health`, `INM_HOOK_NAME=export`, `INM_HOOK_EVENT=health-export` and `INM_HOOK_SCRIPT` with the script path.
