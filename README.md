# Strada Headless

Run the Strada Windows helper under Wine in an unprivileged Proxmox LXC. The installer sets up remote playback, NVIDIA-backed media processing, and a persistent systemd service on Debian 13 amd64. This is an unofficial compatibility project.

## Quick start

Start with a fresh Debian 13 amd64 LXC where `nvidia-smi` already works. Copy this repository into the guest, then run as root inside it.

```sh
./install.sh
```

The installer finds the latest stable Strada release, verifies the download, configures Wine and NVIDIA compatibility, and starts `strada.service`. Pass `--name NAME` to choose a Strada display name before first sign-in.

On a fresh deployment, authorize Strada in your browser using a separately supplied device-login client. Then share a guest directory and open it from Strada on your Mac.

```sh
strada-headlessctl status
strada-headlessctl share '/mnt/media/Project Test'
```

## Update

Run as root from the project directory inside the guest.

```sh
./update.sh
```

The updater checks Strada’s stable feed each time and keeps the existing Wine prefix, sign-in, and shares.

- [Installation, sign-in, and verification](docs/installation.md)
- [Why the compatibility fixes are needed](docs/compatibility.md)

**Tested configuration.** Debian 13 amd64, Debian Wine `10.0~repack-6`, Strada Windows helper `2026.12.3-1`, and an RTX 5090. On that stack the Mac played remote footage and successfully created proxies for real camera clips. Other versions and GPUs need their own validation.
