# Install and operate Strada Headless

## Prerequisites

- A Debian 13 amd64 machine or unprivileged Proxmox LXC running systemd.
- Working NVIDIA devices and driver libraries. `nvidia-smi -L` must work, and the system needs 64-bit `libcuda.so.1`, `libnvidia-encode.so.1`, and `libnvcuvid.so.1`. The installer tests GPU access again as the service user.
- Outbound access to Strada’s stable release feed, Debian package repositories, and the compatibility downloads. Allow several gigabytes for build dependencies, cached downloads, temporary build files, and the Wine prefix. Allow additional space for media and proxy files.
- A media path visible to the Linux machine or LXC that the service user can traverse and read.

## Install on Linux

Copy or clone this repository to the Debian machine or LXC. You can download the private source archive on a computer that already has access and copy the extracted directory to the target.

```sh
cd /path/to/strada-cli
./install.sh
```

Run the command as root. It installs the newest full package in Strada’s Windows stable feed and checks its SHA-256 against the feed. Setup asks for the Linux service user and group. The defaults are `strada` and its primary group. If the user does not exist, setup offers to create it with GPU group access. For an existing user, setup asks before adding missing `video` or `render` access. The helper and account client run under the selected identity. [Official Windows release feed](https://download.strada.tech/langohr/stable/releases.stable.json)

The installer provisions a dedicated 64-bit Wine prefix and a private Xvfb display. It generates `/etc/systemd/system/strada-agent.service` using the selected user and group. Systemd starts it now and on subsequent boots.

Use `./install.sh --help` for the supported options.

| Option | Behavior |
| --- | --- |
| `--name NAME` | Set the Wine hostname used when the device is first registered. The Linux and Proxmox hostnames stay as configured. |
| `--stock-helper` | Install the original Windows helper with the networking and GPU compatibility fixes. The Mac may hide **Create Proxies** in this mode. |
| `--installer FILE` | Use a local Windows setup EXE or full Windows `.nupkg`. Its package must match an entry in the official stable feed. |
| `--downloads DIRECTORY` | Use a different root-controlled cache for the original upstream archives. |
| `--user USER` | Choose the Linux service user. Its default is `strada`. |
| `--group GROUP` | Choose the Linux service group. Its default is the selected user’s primary group, or a matching group for a newly created user. |
| `--account-client FILE` | Install a trusted, locally supplied Windows account client for terminal sign-in. |
| `--yes` | Accept setup defaults without prompting. Setup also uses those defaults when it runs without a terminal. |

Rerun the same command after a failed download or build. A successful rerun reuses the managed Wine prefix, service configuration, and login. The installer stops if it detects an installation it did not create.

To supply a copy of the Windows setup program, run `./install.sh --installer /path/to/Strada-stable-Setup.exe`. The installer extracts the full package embedded in the EXE after verifying its SHA-256 against the stable feed. [Official Windows setup EXE](https://download.strada.tech/langohr/stable/Strada-stable-Setup.exe)

## Update

From any directory, run as root.

```sh
strada-cli update
```

The updater checks the stable feed and stages the newest release before changing the running service. It preserves the install mode, service user and group, configured device name, Wine prefix, and Strada data. An active service restarts if files change, and the updater restores the previous runtime and service files if startup or the health check fails. A stopped service stays stopped.

Use systemd drop-ins for local service settings so the updater can regenerate the unit. `strada-cli update --installer FILE` accepts a verified local Windows package at the same version or newer. `--downloads DIRECTORY` works as it does for installation. If the latest package is already installed and the service files match, the updater exits without restarting.

To update the CLI and its compatibility scripts from a newer checkout, run `./scripts/strada-cli update` from that checkout. For an earlier managed installation, this also switches from `strada.service` to `strada-agent.service` and carries over its drop-ins and boot enablement.

## Manage the account and device name

First-time enrollment requires your Strada account and browser approval. Setup installs the Windows helper. Terminal sign-in uses a separate, trusted Windows account client supplied by the operator. The client must implement `-pipe PIPE -dll DLL login` and be readable by the service user.

Pass `--account-client /path/to/account-client.exe` to install the client at `/etc/strada-headless/account-client.exe`. Then `strada-cli login` can use it automatically. Setup defaults to Yes when it asks whether to log in immediately and prints the command to use later if you skip. Once Strada confirms sign-in, the CLI shows the cache and folder-sharing commands.

```sh
strada-cli rename Media-Server
strada-cli login /path/to/account-client.exe
strada-cli sign-out /path/to/account-client.exe
```

`sign-out` calls the client’s `logout` action. It requires a client that implements that action. The tested Windows helper exposes neither operation in its built-in CLI.

`rename` changes the Wine name Strada reads at enrollment and restarts the helper if it is running. The guest hostname and registration stay intact. Strada may retain the original name of an already enrolled device. Set the name before first login to have it picked up at enrollment.

## Share media

```sh
strada-cli share '/mnt/media/Project Test'
strada-cli list
strada-cli unshare '/mnt/media/Project Test'
```

`share` and `unshare` use the Windows helper’s built-in share operations. For a mounted drive, use its Linux path as seen by the machine running Strada. The service account needs read access to the directory and traversal access to its parents. `unshare` removes the Strada share while keeping the media directory. On the Mac, look for the new device, open the share, and play a video. To generate proxies for footage in nested camera directories, open the context menu on the parent footage folder and choose **Create Proxies**.

`strada-cli list` reads the helper’s local share records and can run while the helper is stopped. An offline share appears if its path is still in those records. The Mac app can show offline entries missing from this list. If you know the original Linux path, `strada-cli unshare DIRECTORY` can still remove such an entry.

## Configure proxy jobs

These commands require a separately supplied, trusted private client at `/etc/strada-headless/proxy-client.exe`, owned by root and readable by the service account. A client that supplies only the sign-in commands cannot manage proxies. The proxy controls currently target the checksum-verified `2026.12.3-1` proxy-enabled helper.

```sh
strada-cli proxy create '/mnt/media/Project/Footage' --resolution half --codec h265 --layout premiere
strada-cli proxy status '/mnt/media/Project/Footage'
strada-cli proxy layout '/mnt/media/Project/Footage' resolve
strada-cli proxy create '/mnt/media/Other Project/Footage' --layout mirrored
strada-cli proxy layout '/mnt/media/Other Project/Footage' custom \
  --destination '/mnt/media/Delivery' --subdir 'Review Proxies'
```

Resolution accepts `original`, `half`, and `quarter`. For a 3840×2160 source, `half` requests 1920×1080 and `quarter` requests 960×540. Codec accepts `h265`, `av1`, and `prores-proxy`. Availability depends on the helper and its encoders. Layout accepts `premiere`, `resolve`, `final-cut`, `mirrored`, and `custom`. Creating a job defaults to `original`, `h265`, and `premiere`.

Mirrored adds `_Proxies` to the source folder’s name and preserves its subfolders and file basenames. `--destination` sets where the Custom virtual folder appears and accepts an absolute path inside a folder shared by the same helper. `--subdir` sets its name. Both flags work independently with `--layout custom` on `proxy create` or `custom` on `proxy layout`. Without a destination, the CLI uses the footage folder’s parent if it is shared, or the footage folder itself when it is the share root. With no subfolder name, the helper uses its default. The helper's current Directory layout implements these options. The cache holds the generated files regardless of layout.

The proxy client must print `proxy-v1` and exit successfully when invoked with that argument alone. Mirrored and Custom also require the `proxy-v2` handshake. The CLI runs the client under the service account with `-pipe PIPE -dll DLL` followed by `proxy-create WINDOWS_DIRECTORY RESOLUTION CODEC LAYOUT`, `proxy-status WINDOWS_DIRECTORY`, or `proxy-layout WINDOWS_DIRECTORY [LAYOUT]`. For Custom, it appends `--destination WINDOWS_DIRECTORY` and adds `--subdir NAME` if supplied. The client must reject attempts to create a job that already exists and report unsupported selections clearly. Reading or changing the layout uses the helper’s per-folder layout operation.

## Change cache storage

```sh
strada-cli cache path
strada-cli cache set '/mnt/fast-storage/Strada Cache'
strada-cli cache move '/mnt/another-drive/Strada Cache'
```

`set` tells the Windows helper to use the destination through its built-in `--cache` option. `move` copies the old cache into an empty destination before switching and keeps the original copy for recovery. Allow time for the copy while an active service is stopped. The destination needs to be writable by the service user and mounted before the service starts. The Wine prefix, account data, and shared media stay in their original locations.

For a root-owned mount, create a dedicated subdirectory with `install -d -m 0750 -o strada -g strada '/mnt/fast-storage/Strada Cache'` before selecting it. If you chose another service account, substitute its user and group.

The setting affects helper-managed storage on this Linux machine. To change cache and pins stored by another device such as your Mac, use that device’s Strada settings. In the tested Premiere Pro layout, Strada presented proxies in a `Proxies` folder next to the source folder. That presentation is separate from the helper’s cache path. [Strada’s cache and pin features](https://strada.tech/pricing)

## Check the service

```sh
strada-cli status
strada-cli logs --follow
strada-cli restart
```

A ready helper before enrollment is expected to be unauthenticated. If playback fails after a disconnect, reopen the preview after the service reconnects. If the Mac hides **Create Proxies**, check whether setup reported the official proxy behavior for this helper build, and confirm that the folder belongs to the new device and is writable where Strada saves proxies. To check active encode utilization during a job, run `nvidia-smi --query-gpu=name,utilization.encoder --format=csv -l 1` inside the guest.

Use `strada-cli stop` and `strada-cli start` to control the running service. To also disable startup at boot, use `systemctl disable --now strada-agent.service`. Reenable it with `systemctl enable --now strada-agent.service`.

| Location | Contents |
| --- | --- |
| `/opt/strada-cli/releases/` | Prepared Windows runtimes and compatibility modules. Earlier installs continue to use their existing runtime path. |
| `/usr/local/libexec/strada-cli/` | Installed support files for updates and service configuration |
| `/etc/strada-headless/strada.env` | Service configuration |
| `/var/lib/strada/` | Local registration, Wine prefix, data, cache, and app logs |
| `/var/cache/strada-headless/downloads/` | Upstream archive cache |
