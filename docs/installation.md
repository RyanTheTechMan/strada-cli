# Install and operate Strada Headless

## Prerequisites

- A fresh unprivileged Debian 13 amd64 Proxmox LXC booted with systemd.
- NVIDIA devices and driver libraries already exposed to the guest. `nvidia-smi -L` must work, and the guest needs 64-bit `libcuda.so.1`, `libnvidia-encode.so.1`, and `libnvcuvid.so.1`. The installer tests GPU access again as the service user.
- Outbound access to Debian package repositories and the pinned upstream downloads. Allow several gigabytes for build dependencies, cached downloads, temporary build files, and the Wine prefix. Allow additional space for media and proxy files.
- A media path visible inside the guest that the `strada` user can traverse and read. Set directory permissions for proxy writes as needed.

## Install inside the LXC

Copy or clone this repository to the guest. For a private GitHub repository, you can download the source archive on a computer that already has access and copy the extracted directory to the LXC.

```sh
cd /path/to/strada-headless
./install.sh --name Photon
```

Run the command as root. The installation creates a dedicated unprivileged `strada` account and provisions a 64-bit Wine prefix, a private Xvfb display, and `strada.service`. It asks systemd to start the service now and on subsequent guest boots. Provisioning is confined to the guest.

Use `./install.sh --help` for the supported options.

| Option | Behavior |
| --- | --- |
| `--name NAME` | Set the Wine hostname used when the device is first registered. The Linux and Proxmox hostnames stay as configured. |
| `--stock-helper` | Install the original Windows helper with the networking and GPU compatibility fixes. The Mac may hide **Create Proxies** in this mode. |
| `--installer FILE` | Supply the complete, verified Windows setup EXE for the pinned Strada release if the Velopack download is unavailable. |
| `--downloads DIRECTORY` | Use a different root-controlled cache for the original upstream archives. |

Rerun the same command after a failed download or build. A successful rerun reuses the managed Wine prefix, service configuration, and login. The installer stops if it detects an installation it did not create. Use a separate fresh guest to test a different build or switch between stock and proxy modes.

## Sign in and share media

First-time enrollment requires your Strada account and browser approval. The Windows helper has no documented headless sign-in command for this pinned version. If you have a trusted device-login client that accepts `-pipe PIPE -dll DLL login`, copy it to a path readable by `strada`, then run the command as root and follow the browser prompt. This repository requires you to supply that client separately.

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

A ready helper before enrollment is expected to be unauthenticated. If playback fails after a disconnect, reopen the preview after the service reconnects. If the Mac continues to hide **Create Proxies**, check that the guest is running the pinned proxy build, that the folder belongs to the new device, and that it is writable where Strada needs to save proxies. To check active encode utilization during a job, run `nvidia-smi --query-gpu=name,utilization.encoder --format=csv -l 1` inside the guest.

To stop serving files and disable startup, run `systemctl disable --now strada.service`. To reenable it, run `systemctl enable --now strada.service`.

| Location | Contents |
| --- | --- |
| `/opt/strada-headless/releases/` | Verified Windows runtime and compatibility modules for the pinned release |
| `/etc/strada-headless/strada.env` | Service configuration |
| `/var/lib/strada/` | Local registration, Wine prefix, data, cache, and app logs |
| `/var/cache/strada-headless/downloads/` | Upstream archive cache |
