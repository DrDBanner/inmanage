# Standard Invoice Ninja Installation in 5 Minutes

On a prepared server, you can go from an empty directory to your first Invoice Ninja login in about five minutes. INmanage sets up the application and administrator account in one pass. You can skip the browser setup wizard and manual Artisan commands.

## 1. Prepare your environment

You’ll need Apache or Nginx, PHP with the required extensions and CLI tools, MySQL or MariaDB, and access to cron. If you’re starting with a bare server, follow the [Debian 13 VM tutorial](./install_invoiceninja_debian13_trixie_vm.md).

Sign in as the application user for this site. Use a new, empty base directory that this user can write to. Replace `billing.example.com` with your domain throughout.

```bash
mkdir -p /var/www/billing.example.com
cd /var/www/billing.example.com
ls -la
```

If the directory already contains a site, stop. For a new site, point the web server’s document root to **`/var/www/billing.example.com/invoiceninja/public`**. INmanage creates the application directory during installation.

```text
/var/www/billing.example.com/
├── inm                     # Project-local CLI
├── .inmanage/              # CLI and configuration
├── .backup/                # Local backups
└── invoiceninja/           # Invoice Ninja application
    └── public/             # Only this directory is served over HTTPS
```

## 2. Install INmanage

Run these commands from the base directory. Project mode keeps the CLI with this site and requires no sudo privileges.

```bash
curl -fsSL https://raw.githubusercontent.com/DrDBanner/inmanage/main/install_inmanage.sh | bash -s -- --mode project
./inm
```

Confirm creation of `.inmanage/.env.inmanage` and review the default paths. Continue using `./inm` from this directory.

## 3. Install Invoice Ninja

**Use a new or empty database.** Provisioning runs `migrate:fresh --seed`, which can erase existing tables.

```bash
./inm core install
```

Choose **Provisioned Installation**. If `.inmanage/.env.provision` is missing, accept the offer to create it. In the editor, set the following values.

- **Site** — Set `APP_URL` to your public URL, for example `https://billing.example.com`.
- **Database** — Enter `DB_HOST`, `DB_PORT`, `DB_DATABASE`, `DB_USERNAME` and `DB_PASSWORD`. If your hosting provider supplied an empty database and user, those credentials are enough.
- **Optional database creation** — To have INmanage create the database and application user, also set `DB_ELEVATED_USERNAME` and `DB_ELEVATED_PASSWORD` for an account with permission to create both.
- **Email** — Fill in the `MAIL_*` settings from your mail provider.

Save the file, exit the editor and confirm the installation. INmanage downloads and verifies the release, generates the application key, initializes the database and creates the administrator account. It also checks PDF support when enabled and schedules the application tasks and daily backups.

## 4. Verify your installation

```bash
./inm core health
```

Review any warnings, especially for permissions, database access and cron. Open the URL from the installation summary, sign in with the initial credentials and change the password immediately. Generate an invoice PDF to check rendering. Once you’ve verified the installation, remove `.inmanage/.env.provision` because it may contain database and mail passwords.

[Watch the installation and provisioning demo](https://github.com/user-attachments/assets/999051b4-ad27-46f6-b75d-10975c56d3ba). The demo uses a MariaDB socket login, which explains the extra `--override-enforced-user` flag.

## Optional automation for new installations

For repeatable deployments, complete step 2 and supply a site-specific `.inmanage/.env.provision` before step 3. Use this command **instead of** the interactive installation on a fresh target with an empty database.

```bash
./inm core install --provision
```

See [provisioning options](../index.md#provisioned-install-default) for unattended setup and [automated offsite backups](../index.md#remote-pull) to keep a copy on another host.
