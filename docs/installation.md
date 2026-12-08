# Install and operate Strada Headless

## Prerequisites

- A fresh unprivileged Debian 13 amd64 Proxmox LXC booted with systemd.
- NVIDIA devices and driver libraries already exposed to the guest. `nvidia-smi -L` must work, and the guest needs 64-bit `libcuda.so.1`, `libnvidia-encode.so.1`, and `libnvcuvid.so.1`. The installer tests GPU access again as the service user.
- Outbound access to Strada’s stable release feed, Debian package repositories, and the compatibility downloads. Allow several gigabytes for build dependencies, cached downloads, temporary build files, and the Wine prefix. Allow additional space for media and proxy files.
- A media path visible inside the guest that the `strada` user can traverse and read. Set directory permissions for proxy writes as needed.

## Install inside the LXC

Copy or clone this repository to the guest. For a private GitHub repository, you can download the source archive on a computer that already has access and copy the extracted directory to the LXC.

```sh
cd /path/to/strada-headless
./install.sh
```

Run the command as root. It installs the newest full package in Strada’s Windows stable feed and checks its SHA-256 against the feed. The installation creates a dedicated unprivileged `strada` account and provisions a 64-bit Wine prefix, a private Xvfb display, and `strada.service`. Systemd starts the service now and on subsequent guest boots. [Official Windows release feed](https://download.strada.tech/langohr/stable/releases.stable.json)

Use `./install.sh --help` for the supported options.

| Option | Behavior |
| --- | --- |
| `--name NAME` | Set the Wine hostname used when the device is first registered. The Linux and Proxmox hostnames stay as configured. |
| `--stock-helper` | Install the original Windows helper with the networking and GPU compatibility fixes. The Mac may hide **Create Proxies** in this mode. |
| `--installer FILE` | Use a local copy of the current full Windows `.nupkg` package. It must match the SHA-256 in the stable feed. |
| `--downloads DIRECTORY` | Use a different root-controlled cache for the original upstream archives. |

Rerun the same command after a failed download or build. A successful rerun reuses the managed Wine prefix, service configuration, and login. The installer stops if it detects an installation it did not create.

## Update inside the LXC

From the project directory in the guest, run as root.

```sh
./update.sh
```

The updater checks the stable feed and stages the newest release before changing the running service. It preserves the install mode, configured device name, Wine prefix, and Strada data. An active service restarts if files change, and the updater restores the previous runtime and service files if startup or the health check fails. A stopped service stays stopped.

Use systemd drop-ins for local service settings so the updater can replace the packaged unit. `--installer FILE` and `--downloads DIRECTORY` work as they do for installation. If the latest package is already installed and the service files match, the updater exits without restarting.

## Sign in and share media

First-time enrollment requires your Strada account and browser approval. The tested Windows helper has no documented headless sign-in command. If you have a trusted device-login client that accepts `-pipe PIPE -dll DLL login`, copy it to a path readable by `strada`, then run the command as root and follow the browser prompt. This repository requires you to supply that client separately.

```sh
strada-headlessctl login /path/to/device-login-client.exe
strada-headlessctl status
strada-headlessctl share '/mnt/media/Project Test'
```

Set the device name before enrollment. In testing, changing Wine’s name took effect when Strada registered the device with that name. An existing Strada device label may retain its earlier value.

The `share` command calls the Windows helper’s built-in share command for the specified directory. It resolves the path inside the guest and runs with the `strada` account’s permissions. On the Mac, look for the new device, open the share, and play a video. To generate proxies for footage in nested camera directories, open the context menu on the parent footage folder and choose **Create Proxies**. Check the Proxies panel for completion and play a generated proxy.

## Check the service

```sh
systemctl is-active strada.service
systemctl is-enabled strada.service
strada-headlessctl status
journalctl -u strada.service -n 50
```

A ready helper before enrollment is expected to be unauthenticated. If playback fails after a disconnect, reopen the preview after the service reconnects. If the Mac hides **Create Proxies**, check whether setup reported the official proxy behavior for this helper build, and confirm that the folder belongs to the new device and is writable where Strada saves proxies. To check active encode utilization during a job, run `nvidia-smi --query-gpu=name,utilization.encoder --format=csv -l 1` inside the guest.

To stop serving files and disable startup, run `systemctl disable --now strada.service`. To reenable it, run `systemctl enable --now strada.service`.

| Location | Contents |
| --- | --- |
| `/opt/strada-headless/releases/` | Prepared Windows runtimes and compatibility modules |
| `/etc/strada-headless/strada.env` | Service configuration |
| `/var/lib/strada/` | Local registration, Wine prefix, data, cache, and app logs |
| `/var/cache/strada-headless/downloads/` | Upstream archive cache |
