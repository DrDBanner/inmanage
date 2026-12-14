# Installation Guide: Invoice Ninja on a Debian 13 VM

Set up a fresh Debian 13 VM with Nginx, PHP 8.4, MariaDB and INmanage. You will sign in over HTTPS, check the services and create your first backup. This walkthrough uses a private test VM, a self-signed certificate and synchronous job processing.

For an existing installation, use the [update guide](../index.md#update-invoice-ninja). For Windows, [prepare Debian on WSL](./debian_wsl.md) first.

**Already have a web server and database?** Start at [Invoice Ninja installation](#9-invoice-ninja-installation) if PHP, the [CLI tools](#8-additional-software) and Chromium are available, your web root points to the future application's `public/` directory, and you have credentials for an empty database. Substitute your own paths, hostname and application user throughout.

## 1. Table of Contents

- [2. Getting Started](#2-getting-started)
- [3. Login via SSH](#3-login-via-ssh)
- [4. Name resolution (DNS)](#4-name-resolution-dns)
- [5. General dependencies](#5-general-dependencies)
- [6. Webserver](#6-webserver)
- [7. Database](#7-database)
- [8. Additional software](#8-additional-software)
- [9. Invoice Ninja Installation](#9-invoice-ninja-installation)
- [10. Login to your Invoice Ninja installation](#10-login-to-your-invoice-ninja-installation)

## 2. Getting Started

Attach the [Debian 13 installer ISO](https://www.debian.org/releases/trixie/debian-installer/) for the VM's architecture. During installation, create a regular user, select a network mirror and enable **SSH server** and **standard system utilities**. Leave the web server task unchecked because section 6.2 installs Nginx.

## 3. Login via SSH

After rebooting, sign in at the VM console. Find the address of the network interface connected to your workstation.

```bash
ip -br address
```

Look for an interface marked `UP` with an address such as `192.168.64.9/24`. Use the address before the slash. If the VM only has NAT access, check your hypervisor's network settings. This guide assumes your workstation can reach the VM directly on TCP ports 22, 80 and 443.

### 3.1. Open a terminal

#### 3.1.1. macOS

Press Command+Space and open Terminal.

#### 3.1.2. Linux

Open the terminal application or use Ctrl+Alt+T.

#### 3.1.3. Windows 11

Open Windows Terminal from the Start menu.

### 3.2. Login

Replace `alex` with your Debian username and use the IP address from the VM console.

```bash
ssh alex@192.168.64.9
```

If the connection times out, check the VM network and firewall. Leave this SSH session open for step 5.

## 4. Name resolution (DNS)

Map the VM address to `billing.debian13vm.local` so your browser can open the same URL that Invoice Ninja uses in its links.

### 4.1. Open hosts file

#### 4.1.1. macOS

Open a second terminal on your workstation and edit the hosts file.

```bash
sudo nano /etc/hosts
```

#### 4.1.2. Linux

In a local terminal, open the hosts file with your preferred editor.

```bash
sudo nano /etc/hosts
```

#### 4.1.3. Windows 11

On Windows, open PowerShell as Administrator and run the following command.

```powershell
notepad "$env:WINDIR\System32\drivers\etc\hosts"
```

### 4.2. Edit hosts file

Append the following line using your VM address. Save the file. In nano, press Ctrl+O, Enter and Ctrl+X.

```text
192.168.64.9 billing.debian13vm.local
```

Open a new terminal on the workstation. Check that the name resolves to your VM address, then connect over SSH. Press Ctrl+C to stop ping on macOS or Linux.

```bash
ping billing.debian13vm.local
```

```bash
ssh alex@billing.debian13vm.local
```

Some clients use multicast DNS for `.local`. If the name fails to resolve, try `ssh alex@192.168.64.9` with your VM address. If that works, check the hosts entry. If both attempts time out, check the VM network and firewall.

### 4.3. Public servers and DNS

Use `billing.debian13vm.local` throughout for a private VM. For a public server, configure DNS for your own hostname, use a certificate issued for that name and replace the example hostname and certificate paths throughout. Skip the self-signed certificate command in that case.

## 5. General dependencies

Run the remaining shell commands on Debian. If you interrupt the guide, reconnect over SSH before continuing.

### 5.1. Sudo installation and activation

Check whether your regular account can use sudo.

```bash
sudo -v
```

If this succeeds, skip to **Install the packages**. Otherwise, open a root shell at the VM console and enter the root password.

```bash
su -
```

In the root shell, replace `alex` with your regular username.

```bash
apt update
apt install sudo
usermod -aG sudo alex
exit
```

Sign out and reconnect so the new group membership takes effect. If APT asks for installation media, check `/etc/apt/sources.list` and `/etc/apt/sources.list.d/` for a `cdrom:` source. Disable that entry and verify that a Debian network mirror is enabled before repeating `apt update`.

**Install the packages** as your regular user after reconnecting.

```bash
sudo apt update
sudo apt install ca-certificates curl openssl nano less cron
sudo systemctl enable --now cron
```

**Resolve the test URL inside the VM.** The workstation entry from section 4 only applies to your workstation. On this private VM, map the same name to the loopback address. If you already have a different entry for this name, correct it with `sudo nano /etc/hosts`.

```bash
grep -Fqw billing.debian13vm.local /etc/hosts ||
  echo '127.0.0.1 billing.debian13vm.local' | sudo tee -a /etc/hosts
getent ahostsv4 billing.debian13vm.local
```

## 6. Webserver

Section 6.2 creates the base directory. INmanage adds the application directory during installation.

```text
/var/www/billing.debian13vm.local/
├── .inmanage/           # CLI configuration and local hooks
├── .backup/             # Local backups
└── invoiceninja/        # Invoice Ninja release and application settings
    └── public/          # Only this directory is served by Nginx
```

### 6.1. Certificate installation

Generate the self-signed certificate for your private VM.

```bash
sudo openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout /etc/ssl/private/billing.debian13vm.local.key -out /etc/ssl/certs/billing.debian13vm.local.crt \
  -subj '/CN=billing.debian13vm.local' -addext 'subjectAltName=DNS:billing.debian13vm.local'
```

### 6.2. nginx

```bash
sudo apt install nginx
sudo install -d -o www-data -g www-data -m 0750 /var/www/billing.debian13vm.local
```

Save the following site configuration. The quoted heredoc keeps Nginx variables intact.

```bash
sudo tee /etc/nginx/sites-available/billing.debian13vm.local >/dev/null <<'EOF'
server {
    listen 80;
    server_name billing.debian13vm.local;
    return 301 https://billing.debian13vm.local$request_uri;
}
server {
    listen 443 ssl;
    server_name billing.debian13vm.local;
    ssl_certificate /etc/ssl/certs/billing.debian13vm.local.crt;
    ssl_certificate_key /etc/ssl/private/billing.debian13vm.local.key;
    root /var/www/billing.debian13vm.local/invoiceninja/public;
    index index.php;
    client_max_body_size 144M;
    access_log /var/log/nginx/billing.debian13vm.local.access.log;
    error_log /var/log/nginx/billing.debian13vm.local.error.log;
    add_header X-Content-Type-Options nosniff;

    location / {
        try_files $uri $uri/ /index.php?$query_string;
    }
    location = /index.php {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/run/php/php8.4-fpm.sock;
        fastcgi_read_timeout 330s;
    }
    location ~ \.php$ { return 404; }
    location ~ /\. { deny all; }
}
EOF
sudo ln -s /etc/nginx/sites-available/billing.debian13vm.local /etc/nginx/sites-enabled/
sudo nginx -t && sudo systemctl reload nginx
```

If Nginx fails to start, use `sudo ss -ltnp` to check which process owns ports 80 and 443. If Apache already serves other sites, resolve the port conflict before enabling this site.

### 6.3. Scripting language

#### 6.3.1. PHP 8.4

**Install PHP and its extensions.** Debian 13 provides [PHP 8.4](https://packages.debian.org/trixie/php8.4-fpm) directly. Nginx sends web requests to PHP-FPM. INmanage and cron use PHP CLI.

```bash
sudo apt install php8.4-cli php8.4-fpm php8.4-opcache php8.4-mysql \
  php8.4-xml php8.4-mbstring php8.4-bcmath php8.4-curl php8.4-zip php8.4-gd \
  php8.4-intl php8.4-soap php8.4-gmp php-imagick
```

**Set shared limits.** Run the following blocks in Bash. They replace only the two `99-invoiceninja.ini` files and leave Debian's `php.ini` files intact. These settings apply to all PHP 8.4 sites on this VM. Adjust the timezone before pasting.

```bash
sudo tee /etc/php/8.4/{cli,fpm}/conf.d/99-invoiceninja.ini >/dev/null <<'EOF'
date.timezone=Europe/Berlin
memory_limit=1024M
realpath_cache_size=4096K
realpath_cache_ttl=600
max_input_vars=10000
max_input_time=300
upload_max_filesize=128M
post_max_size=144M
log_errors=On
display_startup_errors=Off
EOF
```

The 144 MB request limit matches Nginx and leaves room for form fields alongside a 128 MB file. If you raise the upload limit, increase both `post_max_size` and `client_max_body_size` too. The memory limit applies per script. Allow for concurrent requests, MariaDB and Chromium when sizing the VM.

**Configure web requests and OPcache.** Start with 256 MB of shared bytecode cache on a small VM. The file limit leaves room for Invoice Ninja and its dependencies. [Timestamp checks](https://www.php.net/manual/en/opcache.configuration.php#ini.opcache.validate-timestamps) let PHP pick up changed scripts after updates. The Nginx read timeout in section 6.2 allows for long imports.

```bash
sudo tee -a /etc/php/8.4/fpm/conf.d/99-invoiceninja.ini >/dev/null <<'EOF'
max_execution_time=300
cgi.fix_pathinfo=0
display_errors=Off
opcache.enable=1
opcache.memory_consumption=256
opcache.interned_strings_buffer=32
opcache.max_accelerated_files=50000
opcache.save_comments=1
opcache.validate_timestamps=1
opcache.revalidate_freq=0
EOF
```

**Configure command-line jobs.** Let long Artisan commands finish without a PHP execution deadline. Short-lived CLI processes do not share the FPM cache.

```bash
sudo tee -a /etc/php/8.4/cli/conf.d/99-invoiceninja.ini >/dev/null <<'EOF'
max_execution_time=0
opcache.enable_cli=0
EOF
sudo chmod 0644 /etc/php/8.4/{cli,fpm}/conf.d/99-invoiceninja.ini
```

**Check and activate the configuration.** If you need to repeat the setup, start at **Set shared limits** to avoid appending duplicate entries.

```bash
sudo nginx -t && sudo php-fpm8.4 -t &&
  sudo systemctl enable --now nginx php8.4-fpm &&
  sudo systemctl restart php8.4-fpm
```

Check the values loaded by each PHP runtime. The last command should list the socket configured in Nginx.

```bash
php8.4 -i | grep -E '^(memory_limit|max_execution_time|opcache.enable_cli) =>'
sudo php-fpm8.4 -i | grep -E '^(memory_limit|max_execution_time|opcache.enable|opcache.memory_consumption|opcache.validate_timestamps|opcache.revalidate_freq) =>'
ls -l /run/php/php8.4-fpm.sock
```

Expect `1024M` for both memory limits. CLI should show `0` for execution time and `Off` for CLI caching. FPM should show `300` for execution time, OPcache `On`, cache size `256`, timestamp validation `On` and revalidation frequency `0`.

## 7. Database

### 7.1. MariaDB

```bash
sudo apt install mariadb-server mariadb-client
sudo systemctl enable --now mariadb
systemctl is-active nginx php8.4-fpm mariadb cron
```

Expect four lines reading `active`. If one fails, inspect it with `sudo systemctl status` followed by its service name.

Check that MariaDB accepts local administrator access through the Unix socket. Expect `root@localhost`.

```bash
sudo mariadb -Nse 'SELECT CURRENT_USER()'
```

INmanage will create the database and application user in section 9.2. Generate a password for the new `ninja` user and save it in your password manager. Leave MariaDB's root login unchanged.

```bash
openssl rand -hex 24
```

## 8. Additional software

```bash
sudo apt install git jq rsync zip unzip composer chromium fonts-liberation
```

SnapPDF uses [Chromium](https://packages.debian.org/trixie/amd64/chromium/filelist) to render invoices. Installing the Debian package brings in its browser libraries. The [Liberation fonts](https://packages.debian.org/trixie/fonts-liberation) provide common typefaces. Chromium needs writable profile and cache directories under the home directory of `www-data`. Create these directories before provisioning so that the installer can render its test PDF.

```bash
sudo install -d -o www-data -g www-data -m 0700 /var/www/.config /var/www/.cache
sudo -u www-data -H /usr/bin/chromium --version
```

## 9. Invoice Ninja Installation

### 9.1. Install INmanage CLI

Install the CLI system-wide. From your regular account, run the initial configuration as `www-data` inside the project directory.

```bash
curl -fsSL https://raw.githubusercontent.com/DrDBanner/inmanage/main/install_inmanage.sh | sudo bash -s -- --mode system
inm -h
sudo -u www-data -H bash -c 'cd /var/www/billing.debian13vm.local && exec inm'
```

Answer `yes` when asked to create a configuration. Accept the default paths and answer `Y` at **FORCE_READ_DB_PW** (`INM_DB_FORCE_READ_PW_ENABLE`) so unattended backups can read the app's database password. INmanage stores these settings in `.inmanage/.env.inmanage`.

<a href="https://github.com/user-attachments/assets/342ca8a9-4ab5-4d16-ba56-43acd9c5f6ec" target="_blank">
  <img src="https://github.com/user-attachments/assets/777f1217-1d7d-4c65-bb85-db6d36b57644" alt="Install CLI Config" width="100%">
</a>

### 9.2. Provisioned install (single file)

Run this once on a fresh VM with an unused database name and username. The `--force` flag allows the installer to replace an existing installation. For this step, `sudo` and `--override-enforced-user` let INmanage connect to MariaDB as local `root` through the Unix socket. The application runs as `www-data` and uses its own database account.

```bash
sudo bash -c 'cd /var/www/billing.debian13vm.local && exec inm core install --force --override-enforced-user --cron-mode=system'
```

1. Choose **provisioned** and confirm that INmanage should create `.inmanage/.env.provision`. It opens the new file in nano. If the file already exists, review it before starting the installer.
2. Update the entries below and add any missing keys. Replace `REPLACE_WITH_PASSWORD` with the password from section 7. Leave `APP_KEY` empty so INmanage can generate it.
3. Choose the email settings below before saving. Installation continues as soon as you close the editor.

```dotenv
APP_URL=https://billing.debian13vm.local
DB_HOST=localhost
DB_PORT=3306
DB_DATABASE=ninja
DB_USERNAME=ninja
DB_PASSWORD=REPLACE_WITH_PASSWORD
DB_ELEVATED_USERNAME=root
DB_ELEVATED_PASSWORD=auth_socket
QUEUE_CONNECTION=sync
PDF_GENERATOR=snappdf
SNAPPDF_CHROMIUM_PATH=/usr/bin/chromium
SNAPPDF_SKIP_DOWNLOAD=true
```

Keep `DB_HOST=localhost`. The value `auth_socket` tells INmanage to use the local Unix socket for the MariaDB administrator. Enter it literally. The application uses `DB_USERNAME=ninja` and the generated password.

With `sync`, the application handles jobs during the request. If you already operate a background worker, match its queue connection and follow [Custom health checks](./custom_health_checks.md#monitor-an-artisan-queue).

#### Optional email and heartbeat

To send a health report by email, enter your SMTP provider's settings and a recipient in the same provision file. Replace the example values. The example schedules a check at 06:00 and sends mail for warnings and errors. Set the level to `OK` for a report after every run.

```dotenv
MAIL_MAILER=smtp
MAIL_HOST=smtp.example.com
MAIL_PORT=587
MAIL_USERNAME=ops@example.com
MAIL_PASSWORD=REPLACE_WITH_SMTP_PASSWORD
MAIL_ENCRYPTION=tls
MAIL_FROM_ADDRESS=ops@example.com
MAIL_FROM_NAME=Billing
INM_NOTIFY_ENABLE=true
INM_NOTIFY_TARGETS_LIST=email
INM_NOTIFY_EMAIL_TO_LIST=ops@example.com
INM_NOTIFY_HEARTBEAT_ENABLE=true
INM_NOTIFY_HEARTBEAT_TIME=06:00
INM_NOTIFY_HEARTBEAT_LEVEL=WARN
```

If you are skipping email, use these settings in the same file instead.

```dotenv
INM_NOTIFY_ENABLE=false
INM_NOTIFY_HEARTBEAT_ENABLE=false
```

Review the database name, username and URL. Press Ctrl+O, Enter and Ctrl+X. INmanage creates the database and user, then installs Invoice Ninja. [Provisioned installation details](../index.md#provisioned-install-default)

Wait for the installation summary and keep the login details handy. The default schedule includes the Artisan scheduler and backups. Enabling heartbeat in the provision file adds its cron entry.

<a href="https://github.com/user-attachments/assets/999051b4-ad27-46f6-b75d-10975c56d3ba" target="_blank">
  <img src="https://github.com/user-attachments/assets/dcaa1fc8-727b-4cae-b13f-3818763a76e2" alt="Install IN" width="100%">
</a>

### 9.3. First Invoice Ninja Backup

After the installation succeeds, remove the provision file containing the database password.

```bash
sudo rm /var/www/billing.debian13vm.local/.inmanage/.env.provision
```

Open a shell as the application owner. Use this command again if you reconnect later.

```bash
sudo -u www-data -H bash -c 'cd /var/www/billing.debian13vm.local && exec bash'
```

Run the following commands in that shell through section 9.4. Create and verify your first backup.

```bash
inm core backup
ls -lh .backup/
```

On a fresh installation, INmanage may skip `public/uploads` because the directory does not exist yet. If you have already uploaded files, check where the app stores them and confirm that the backup includes them.

On this fresh installation, verify the newest bundle. Check the printed filename against the backup summary.

```bash
(
  cd .backup || exit 1
  bundle=$(ls -t InvoiceNinja_*.tar.gz | head -n 1)
  echo "$bundle"
  sha256sum -c "$bundle.sha256" && tar -tzf "$bundle" | less
)
```

Expect `OK` from the checksum check. Look for `db.sql`, the application `.env` and storage files. Press Q to leave the listing. [Copy backups offsite](../index.md#offsite-backups) and [configure heartbeat delivery](../index.md#heartbeat-notifications-inmanage) once your mail or webhook settings are ready.

### 9.4. Health check

```bash
inm core health --checks=APP,DB,PHP,EXT,CRON
inm core health --checks=SNAPPDF
```

The SnapPDF check should report `Render ok`. If Chromium cannot create its profile, check the ownership of the directories created in [section 8](#8-additional-software).

If you configured email, check the recipient's inbox for the setup message. To repeat the delivery test, run `inm core health --notify-test`. For a wider check, run `inm core health --format=failed` to focus on warnings and errors. [Heartbeat settings](../index.md#heartbeat-notifications-inmanage)

Return to your regular account.

```bash
exit
```

Check the system cron file. Look for `www-data` on both lines, with `artisan schedule:run` every minute and `core backup` daily. System jobs do not appear in `crontab -l`.

```bash
sudo grep -F '/var/www/billing.debian13vm.local' /etc/cron.d/inmanage-*
```

From the VM, check the HTTPS response using the certificate from section 6.1. Expect HTTP 200 or a redirect to the login page.

```bash
curl --cacert /etc/ssl/certs/billing.debian13vm.local.crt \
  -sS -o /dev/null -w 'HTTP %{http_code}\n' https://billing.debian13vm.local/
```

## 10. Login to your Invoice Ninja installation

Open <https://billing.debian13vm.local> in your workstation browser. If the browser warns about the self-signed certificate, check that the address matches your private VM before continuing.

Sign in with the credentials from the installation summary. A fresh provisioned installation uses these defaults.

- **Username** `admin@admin.com`
- **Password** `admin`

Change the default password immediately. Create a sample invoice and verify that it renders correctly as a PDF.

### Troubleshooting

For a 502 response, run these diagnostics from your regular account. Compare the socket path with `fastcgi_pass` in section 6.2.

```bash
sudo systemctl status php8.4-fpm --no-pager
ls -l /run/php/
sudo tail -n 30 /var/log/nginx/billing.debian13vm.local.error.log
```

If login works but PDF generation fails, verify the browser path in `invoiceninja/.env` and rerun the SnapPDF check.

---

If this guide helped you, [give INmanage a star on GitHub](https://github.com/DrDBanner/inmanage) and bookmark the repository for future updates.
