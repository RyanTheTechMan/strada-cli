# Strada CLI

Run the Strada Windows helper under Wine on Debian Linux or in an unprivileged Proxmox LXC. The installer sets up remote playback, NVIDIA-backed media processing, and a persistent systemd service on Debian 13 amd64. This is an unofficial compatibility project.

## Quick start

Start on Debian 13 amd64 with systemd and working `nvidia-smi`. Copy this repository to the Linux machine or LXC, then run as root.

```sh
./install.sh
```

The installer finds the latest stable Strada release, verifies the download, configures Wine and NVIDIA compatibility, and starts `strada.service`. The setup prompt defaults to creating a dedicated `strada` user with GPU access. Pass `--name NAME` to choose a Strada display name before first sign-in.

After installation, use `strada-cli` from any directory.

```sh
strada-cli login /path/to/account-client.exe
strada-cli status
strada-cli share '/mnt/media/Project Test'
strada-cli update
```

Run `strada-cli --help` for device naming, sign-out, sharing, cache storage, and service controls. Login and sign-out use a separately supplied account client. The updater checks Strada’s stable feed and keeps the existing Wine prefix, sign-in, and shares.

## Move the cache

This directory can contain the Linux helper’s playback cache, generated proxies, and pinned files. Each device manages its own local cache, so files cached or pinned on a Mac stay with that Mac.

```sh
strada-cli cache path
strada-cli cache move '/mnt/fast-storage/Strada Cache'
```

Use an empty destination on a mounted drive that the `strada` user can write to. `move` stops the running helper for the copy and keeps the original cache for recovery. To point Strada at a directory without copying the existing cache, use `strada-cli cache set DIRECTORY`. [Cache storage and mount permissions](docs/installation.md#change-cache-storage)

- [Installation, sign-in, and verification](docs/installation.md)
- [Why the compatibility fixes are needed](docs/compatibility.md)

**Tested configuration.** Debian 13 amd64, Debian Wine `10.0~repack-6`, Strada Windows helper `2026.12.3-1`, and an RTX 5090. On that stack the Mac played remote footage and successfully created proxies for real camera clips. Other versions and GPUs need their own validation.
