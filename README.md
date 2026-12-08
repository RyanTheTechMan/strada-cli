# Strada Headless

Run the Strada Windows helper under Wine in an unprivileged Proxmox LXC. The installer sets up remote playback, NVIDIA-backed media processing, and a persistent systemd service on Debian 13 amd64. This is an unofficial compatibility project.

## Quick start

Start with a fresh Debian 13 amd64 LXC where `nvidia-smi` already works. Copy this repository into the guest, then run as root inside it.

```sh
./install.sh --name Photon
```

Choose any DNS hostname label for the Strada display name, or omit `--name` to use Wine’s default. The installer configures Wine, downloads and checks the pinned upstream components, builds the compatibility modules, and starts `strada.service`.

On a fresh deployment, authorize Strada in your browser using a separately supplied device-login client. Then share a guest directory and open it from Strada on your Mac.

```sh
strada-headlessctl status
strada-headlessctl share '/mnt/media/Project Test'
```

- [Installation, sign-in, and verification](docs/installation.md)
- [Why the compatibility fixes are needed](docs/compatibility.md)

**Tested configuration.** Debian 13 amd64, Debian Wine `10.0~repack-6`, Strada Windows helper `2026.12.3-1`, and an RTX 5090. On that stack the Mac played remote footage and successfully created proxies for real camera clips. Other versions and GPUs need their own validation.
