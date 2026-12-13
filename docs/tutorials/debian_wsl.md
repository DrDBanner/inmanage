# Prepare Debian on Windows with WSL 2

Use this setup for a local Invoice Ninja instance on Windows. The Debian tutorials assume systemd manages Nginx, PHP-FPM, MariaDB and cron. WSL must be running for scheduled backups and heartbeats to execute.

## Install or open Debian

Open PowerShell as Administrator. Check your existing distributions first.

```powershell
wsl --list --verbose
```

If Debian is missing, install it and restart Windows if prompted. Create your Linux username and password on first launch.

```powershell
wsl --install -d Debian
```

For an existing WSL 1 installation, back up the distribution before [converting it to WSL 2](https://learn.microsoft.com/en-us/windows/wsl/basic-commands#set-wsl-version-to-1-or-2). Use the distribution name reported above.

```powershell
wsl --set-version Debian 2
```

Open Debian from Windows Terminal or run `wsl -d Debian`. [Microsoft WSL installation guide](https://learn.microsoft.com/en-us/windows/wsl/install)

## Check the service manager

In Debian, check the release and the process running as PID 1.

```bash
cat /etc/os-release
ps -p 1 -o comm=
```

If PID 1 is already `systemd`, continue to the next section. Otherwise, edit `/etc/wsl.conf` with sudo. Add the following setting under the existing `[boot]` section or create the section if needed.

```ini
[boot]
systemd=true
```

Save your work in all WSL distributions. In PowerShell, restart WSL and open Debian again.

```powershell
wsl --shutdown
wsl -d Debian
```

Repeat the PID 1 check. Expect `systemd`. [Microsoft systemd instructions](https://learn.microsoft.com/en-us/windows/wsl/systemd)

## Continue with your Debian release

Run Linux commands in the Debian terminal. Use the Linux filesystem under `/var/www` for the project. The terminal already gives you shell access, so you can skip SSH.

- **Debian 13 (Trixie)** — Map `billing.debian13vm.local` to `127.0.0.1` in the Windows hosts file when using WSL localhost forwarding. Continue with [General dependencies](./install_invoiceninja_debian13_trixie_vm.md#5-general-dependencies).
- **Debian 12 (Bookworm)** — Use `billing.debian12vm.local` for the same mapping and follow [General dependencies](./install_invoiceninja_debian12_bookworm_vm.md#5-general-dependencies).

If Windows already uses ports 80 or 443, resolve the conflict before opening the site. Check access from Windows after starting Nginx. [Accessing Linux services from Windows](https://learn.microsoft.com/en-us/windows/wsl/networking#accessing-linux-networking-apps-from-windows-localhost)
