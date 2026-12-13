# Invoice Ninja with Docker and INmanage

## Is INmanage worth it in Docker?

**Yes, if you still back up Invoice Ninja by hand or maintain your own backup and monitoring scripts.** INmanage automates that work and gives you a single backup you can use to recover invoices and attachments together.

Why does that matter in Docker? After a failed upgrade, Compose can start the previous image again. If the upgrade changed the database, rolling back the image alone leaves you with the new database schema.

- **Less routine work.** One scheduled INmanage job bundles the database dump, app settings including `APP_KEY`, and mounted files. It generates a checksum and prunes old backups according to your retention settings.
- **A recovery plan you can try before upgrading.** Restore the bundle into a separate Compose project with the matching image tag. Open a familiar invoice and download its attachment to confirm both came back.
- **Earlier warning of outages.** A scheduled heartbeat can alert you when the HTTP endpoint fails even while the database still responds. Run the check from another machine to catch a Docker host outage too.

You still maintain the INmanage image or build, grant access to the data, schedule jobs, and copy backups offsite. If you already automate these tasks, regularly verify restores, and monitor the app, **the extra setup may offer little benefit**.

## Choose your setup

**New to Docker?** Start with the [sidecar tutorial](./docker_inmanage_sidecar.md). It takes you from the first Invoice Ninja login through a backup and a practice restore. A sidecar is a separate container that runs only when you start an INmanage job.

| If you already have… | Follow this tutorial | How you update Invoice Ninja |
| --- | --- | --- |
| An official Debian or Octane stack | [Add a sidecar](./docker_inmanage_sidecar.md#2-add-the-inmanage-sidecar) | Deploy the new official image with Compose. |
| Your own build based on an official image | [Include INmanage in the app image](./docker_inmanage_derived.md) | Rebuild with the new base image and deploy with Compose. |
| Your own PHP runtime with a writable app directory | [Let INmanage manage the release files](./docker_inmanage_custom.md) | Run `inm core update` inside the runtime. |

## How the official stacks work

Both official images include Invoice Ninja. On first startup, Compose supplies the settings and starts the services. The app initializes the database. You can use either image with a sidecar or as the base for your own build.

| Component | Debian | Octane |
| --- | --- | --- |
| How a request reaches Invoice Ninja | `nginx` serves static files and forwards PHP requests to PHP-FPM in `app`. | FrankenPHP in `app` serves HTTP directly. |
| Where background jobs run | The app container runs the queue workers and scheduler. | Separate `app-worker` and `app-scheduler` containers use the same release as `app`. |
| HTTP check from the sidecar | `http://nginx/health` | `http://app/health` |

Containers reach each other by service name. Inside the sidecar, `localhost` points to the sidecar itself. Use the addresses above to check the app internally, or the published URL to check the route users take. [Compose networking](https://docs.docker.com/compose/how-tos/networking/)

### Where your data lives

- **Database and files.** The `mysql` service stores invoice records. The `app_storage` volume holds persistent files. Give INmanage access to both and mount any separate uploads directory you need to recover. Redis handles cache, jobs, or sessions according to your settings.
- **Settings.** The upstream project's `.env` supplies Compose variables and Invoice Ninja settings. INmanage reads its own paths, retention policy, and notification settings from `.env.inmanage`.
- **Recovery copies.** The tutorials write backups to `inmanage-backups/` on the host. Keep an offsite copy with the checksum, Compose files, and matching image tag so you can rebuild on another host.

<a name="backups-in-docker"></a>

## Common tasks with a sidecar

- [Create and verify a backup](./docker_inmanage_sidecar.md#3-backups-in-docker) · [Restore into a separate project](./docker_inmanage_sidecar.md#4-restore-into-a-separate-project)
- [Configure health checks and heartbeat](./docker_inmanage_sidecar.md#health-and-heartbeat) · [Schedule jobs on the Docker host](./docker_inmanage_sidecar.md#schedule-from-the-docker-host)
- [Update Invoice Ninja](./docker_inmanage_sidecar.md#update-invoice-ninja) · [Update INmanage](./docker_inmanage_sidecar.md#update-inmanage)

[Back to the INmanage documentation](../index.md#containers--vms-onboarding-invoice-ninja-and-inmanage)
