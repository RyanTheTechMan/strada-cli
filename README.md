# Strada CLI

Run the Strada Windows helper under Wine on Debian Linux or in an unprivileged Proxmox LXC. The installer sets up remote playback, NVIDIA-backed media processing, and a persistent systemd service on Debian 13 amd64. This is an unofficial compatibility project.

## Quick start

> [!IMPORTANT]
> This repository does not provide the Strada authentication RPC client (`strada-rpc.exe`). You can install the CLI and start the helper, but you cannot sign in or use Strada on a fresh installation until you supply your own copy of `strada-rpc.exe`.

Start on Debian 13 amd64 with systemd and working `nvidia-smi`. With `curl` installed, paste this as root on the Linux machine or inside the LXC.

```sh
bash -c "$(curl -fsSL https://raw.githubusercontent.com/RyanTheTechMan/strada-cli/main/bootstrap.sh)"
```

The command downloads the project and runs the interactive installer. To review the files first or supply a local installer, clone or download this repository and run the installer from that directory.

```sh
./install.sh
```

The installer automatically downloads and verifies the latest stable Windows package from Strada's release feed. Setup asks which Linux user and group should run the helper, defaults to a dedicated `strada` user with GPU access, and generates `strada-agent.service` on the machine. Pass `--name NAME` to choose a Strada display name before first sign-in.

If you already have a [Windows setup EXE](https://download.strada.tech/langohr/stable/Strada-stable-Setup.exe), you can use it with `./install.sh --installer /path/to/Strada-stable-Setup.exe`. The installer verifies the embedded package against Strada's stable feed before extracting it.

Setup offers to log in once the helper is ready. Press Enter to accept the default Yes, or enter `n` to skip. Pass `--account-client /path/to/strada-rpc.exe` during setup to install your copy, or pass its path to `strada-cli login` later. After Strada confirms sign-in, the CLI shows commands for moving the cache and sharing a folder.

Use `strada-cli` from any directory.

```sh
strada-cli login /path/to/strada-rpc.exe
strada-cli status
strada-cli share '/mnt/media/Project Test'
strada-cli list
strada-cli update
```

Run `strada-cli --help` for device naming, sign-out, sharing, cache storage, and service controls. The updater checks Strada’s stable feed and keeps the existing Wine prefix, sign-in, and shares.

## Proxy management

Strada creates proxies for a folder and its subfolders. Use **Create Proxies** in the Strada app for the app’s default settings. To choose a resolution, codec, or layout from Linux, `strada-cli proxy` requires a compatible proxy-enabled helper and a separately supplied private proxy client. This repository supplies the CLI commands. The sign-in client alone cannot submit proxy jobs.

```sh
strada-cli proxy create '/mnt/media/Project Test/Footage' --resolution half --codec h265 --layout premiere
strada-cli proxy status '/mnt/media/Project Test/Footage'
strada-cli proxy layout '/mnt/media/Project Test/Footage' resolve
```

| Option | Values |
| --- | --- |
| Resolution | `original`, `half` (1920×1080 for UHD 4K), `quarter` (960×540 for UHD 4K) |
| Codec | `h265`, `av1`, `prores-proxy` |
| Virtual folder layout | `premiere`, `resolve`, `final-cut`, `mirrored`, `custom` |

Mirrored adds `_Proxies` to the source folder’s name and preserves the camera subfolders and file basenames inside it. With Custom, you can choose an existing shared destination, name the virtual subfolder, or set both. The default destination is the footage folder’s shared parent, or the footage folder itself when it is the share root. Strada supplies the default subfolder name. The generated files are still stored in the helper’s cache.

```sh
strada-cli proxy layout '/mnt/media/Project Test/Footage' mirrored
strada-cli proxy layout '/mnt/media/Project Test/Footage' custom \
  --destination '/mnt/media/Delivery' --subdir 'Review Proxies'
```

Resolution and codec apply when creating a job. Layout controls how the local helper presents the generated proxies. H.265 at Half resolution has been exercised on the tested helper. Codec and layout availability depend on the helper build and its encoders. [Proxy client requirements and command reference](docs/installation.md#configure-proxy-jobs)

## Move the cache

This directory can contain the Linux helper’s playback cache, generated proxies, and pinned files. Each device manages its own local cache, so files cached or pinned on a Mac stay with that Mac.

```sh
strada-cli cache path
strada-cli cache move '/mnt/fast-storage/Strada Cache'
```

Use an empty destination on a mounted drive that the service user can write to. `move` stops the running helper for the copy and keeps the original cache for recovery. To point Strada at a directory without copying the existing cache, use `strada-cli cache set DIRECTORY`. [Cache storage and mount permissions](docs/installation.md#change-cache-storage)

- [Installation, sign-in, and verification](docs/installation.md)
- [Why the compatibility fixes are needed](docs/compatibility.md)

**Tested configuration.** Debian 13 amd64, Debian Wine `10.0~repack-6`, Strada Windows helper `2026.12.3-1`, and an RTX 5090. On that stack the Mac played remote footage and successfully created proxies for real camera clips. Other versions and GPUs need their own validation.

## License

The original CLI, installer, and documentation in this repository are released under the [MIT License](LICENSE). The Wine and NVENC compatibility patches in `patches/` modify upstream projects and retain their respective upstream licenses. Strada, NVIDIA, Wine, and other third-party binaries are downloaded from their own distributors during installation and are not covered by this license.
