# Compatibility notes

The installer and updater choose the newest full package in Strada’s Windows stable feed and verify it against the published SHA-256. They extract the package and run the helper directly under Wine64. The separate Wine and NVIDIA compatibility downloads use known checksums. [Official Windows release feed](https://download.strada.tech/langohr/stable/releases.stable.json)

## Tested versions

| Component | Tested version |
| --- | --- |
| Strada Windows helper | `2026.12.3-1` stable |
| Debian amd64 Wine | `10.0~repack-6` |
| SveSop CUDA and NVDEC wrappers | `nvidia-libs` v1.0.5 |
| SveSop NVENC wrapper | `9f022e368e2534d8faae428c0687076456ef3da7`, built with the input-format patch |
| NVIDIA Windows NVRTC | `12.9.86` |

## DNS and playback

The helper needs a synchronized clock to publish remote playback. Its Rust resolver uses the Windows IP Helper API to find DNS servers. The tested Wine build rejected a valid on-link IPv6 route with a prefix length of zero. The adapter API returned Win32 error 13, which prevented Strada from resolving its time server over HTTPS or NTP. The installer builds a matching application-local `iphlpapi.dll` that accepts this route. Wine loads it only for the helper session, and Strada uses its normal network and certificate verification. [Wine source release](https://dl.winehq.org/wine/source/10.0/)

## CUDA and NVENC

Strada ships a Windows build of GStreamer. The Wine wrappers connect its CUDA, NVDEC, and NVENC calls to the existing NVIDIA Linux driver in the guest. The pinned NVENC wrapper forwarded the query for supported input formats to a count-only API. GStreamer needs the actual list to register its NVIDIA encoder elements. The patch forwards the buffer and capacity to the correct API. NVIDIA’s Windows NVRTC DLLs let GStreamer compile CUDA conversion and scaling kernels on demand. [Wine NVIDIA wrappers](https://github.com/SveSop/nvidia-libs/tree/v1.0.5) · [NVENC wrapper source](https://github.com/SveSop/nvenc/tree/9f022e368e2534d8faae428c0687076456ef3da7) · [NVIDIA redistributable archives](https://developer.download.nvidia.com/compute/cuda/redist/cuda_nvrtc/windows-x86_64/)

On the RTX 5090, Strada’s GStreamer runtime produced HEVC with CUDA scaling and the NVIDIA encoder. The application also produced validated proxies from real camera footage requested from the Mac.

### iPhone HEVC proxy decoding

On the tested helper, some 4K iPhone HEVC Main 10 clips fail when Strada tries to pass decoded frames through its CUDA video stage. The launcher prefers software HEVC decoding for the verified `2026.12.3-1` proxy runtime (`61db8a5bd41f4450`). Install and update still fetch the latest stable release automatically. Other releases and stock helper installs keep their usual decoder preferences.

The compatibility setting is:

```ini
[Service]
Environment=GST_PLUGIN_FEATURE_RANK=avdec_h265:512,nvh265dec:0
```

This preference applies to HEVC decoding for the whole helper and can increase CPU usage. Both tested camera originals then produced proxies with NVENC. The stereo AAC track works, and the extra APAC spatial track is omitted from the proxy. An explicit `GST_PLUGIN_FEATURE_RANK` in a systemd drop-in takes precedence. Set `Environment="GST_PLUGIN_FEATURE_RANK="` with `systemctl edit strada-agent.service` and restart the service to restore GStreamer's built-in ranking. [GStreamer decoder ranking](https://gstreamer.freedesktop.org/documentation/gstreamer/running.html#gst_plugin_feature_rank)

## Why Create Proxies appears

The tested Windows helper removes its proxy-encoding capability during startup. The Mac uses the reported capability to decide whether to display **Create Proxies**. The compatibility patch preserves this capability for the exact helper SHA-256 it was tested against. It changes a single branch and leaves Strada’s regular authentication and request handling in place. The installer keeps the original executable beside a patched runtime.

For another helper build, setup uses the official executable and reports that the build uses Strada’s own proxy behavior. Playback and proxy generation on those versions still need validation. Choose `--stock-helper` during initial setup to use the official executable for every release.

## Service and device name

Systemd runs Strada as the dedicated guest user and restarts it on failure. Xvfb supplies a local display with TCP connections disabled. The Wine prefix and Strada state survive service restarts. Before starting the helper, the launcher writes the requested physical DNS hostname into this Wine prefix so Strada can read it during device enrollment.

A fresh Wine prefix reached the Strada helper’s health endpoint both with Xvfb and with no display. In both cases the bundled GStreamer used CUDA scaling and NVENC to encode 90 HEVC frames on the RTX 5090. The service still uses Xvfb for the verified end-to-end Mac playback and proxy workflow. Device sign-in and a proxy job initiated from the Mac remain to be tested without a display.

The compatibility changes live in [`patches/`](../patches). It contains the Wine IP Helper and NVENC source patches, plus the checksum-verified patch recipe for Strada’s Windows executable. The installer applies them locally and generates `strada-agent.service` from the selected Linux account. Each upstream component retains its own license.
