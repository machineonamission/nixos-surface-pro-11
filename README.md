# nixos-surface-pro-11

NixOS support for the **Microsoft Surface Pro 11** (Snapdragon X Elite
X1E80100, codename "Denali"). One module for boot/kernel/firmware + platform
services, and a tuned audio stack that actually produces sound.

## Quick start

```nix
# flake inputs
surface-pro-11.url = "github:machineonamission/nixos-surface-pro-11";
surface-pro-11.inputs.nixpkgs.follows = "nixpkgs";

# in your NixOS config for a SP11 host:
{
  imports = [ inputs.surface-pro-11.nixosModules.default ];
  nixpkgs.overlays = [ inputs.surface-pro-11.overlays.default ];

  hardware.surfacePro11.enable = true;
  hardware.surfacePro11.firmware = /* see below */;
}
```

The audio stack (UCM profile + WirePlumber + loud filter chain) is enabled
automatically alongside the hardware module:

```nix
hardware.surfacePro11.audio.enable = true;            # default: follows enable
hardware.surfacePro11.audio.loudFilterChain = true;   # default: true
```

## Firmware (not redistributable)

Microsoft ships proprietary firmware blobs for this device (GPU secure
firmware, ADSP/CDSP images + DTBs) that the panel/GPU/DSP subsystems
require. This flake **cannot ship them**. Set:

```nix
hardware.surfacePro11.firmware = pkgs.runCommand "sp11-firmware" {} ''
  mkdir -p $out/lib/firmware/qcom/x1e80100
  cp -r ./microsoft $out/lib/firmware/qcom/x1e80100/microsoft  # adsp_dtb/cdsp_dtb .dtbmbn,
  chmod -R a+rX $out                                            # qcadsp8380/qccdsp8380,
                                                                # qcdxkmsuc8380.mbn
'';
```

The bytes can be extracted from Microsoft's Surface Pro 11 firmware MSI
(`SurfacePro11_ARM_Win11_26100_*.msi`, `cabextract` on `firmware.cab` → the
`qcom/x1e80100/microsoft/Denali` folder). Keep them in a **private** repo or
fetcher. Without them the system still boots to the kernel, but the display
panel and DSPs stay dead — `warnings` will nag you.

## Modules

| option | what it does |
| --- | --- |
| `hardware.surfacePro11.enable` | sp11 kernel (7.2.0-sp11-73beta1, turbineBMW's port), DTB + systemd-boot wiring, AudioReach topology, WCN7850 board firmware, Bluetooth address fixup, cpufreq boost, iptsd |
| `hardware.surfacePro11.firmware` | your private non-redistributable firmware package |
| `hardware.surfacePro11.audio.enable` | UCM2 overlay + WirePlumber no-suspend rule for the speaker sink |
| `hardware.surfacePro11.audio.loudFilterChain` | "Internal speakers" PipeWire filter chain (Dolby-derived EQ/limiter tuning from Windows) |

## Status / known gaps

- **Working** (all verified on a real MelTab1, Dec 2026): boot, WiFi (WCN7850),
  Bluetooth, touch + pen (iptsd), sound (both speakers + mics through
  PipeWire), cpufreq boost, suspend (deep).
- **Audio**: the `alsaucm set _device` interface was removed in alsa-lib
  1.2.16, and upstream UCM has no SP11 match. Our overlay teaches the
  x1e80100 UCM dispatcher to match this DMI and load the rootfs confs.
  The WSA884x amps don't survive SoundWire resume, so the speaker node is
  pinned unsuspended (WirePlumber rule); the raw sink is hidden behind the
  filter chain.
- **Not yet**: hardware video decode (Venus/iris — the DT node exists but the
  7.2 port's venus driver lacks `x1e80100-iris`/`sm8550-iris` support and we
  have no firmware blob; needs the IRIS patch port from dwhinham's 7.3.4
  tree), ISP cameras (needs the qualcomm-isp runtime + tuning assets), face
  unlock (facelock + IR sensor), charge limiting.

## Sources

- [turbineBMW/surface-pro-11-linux](https://github.com/turbineBMW/surface-pro-11-linux) — kernel port + userspace fixes (MIT)
- [dwhinham's Arch kernel + firmware harvest](https://github.com/dwhinham/archlinux-repo) — IRIS video codec patch, sp11-firmware
- [linux-msm/audioreach-topology](https://github.com/linux-msm/audioreach-topology) — sound topology
- turbineBMW's [omarchy packages](https://github.com/turbineBMW/surface-pro-11-omarchy) — audio tuning (Dolby), face unlock, camera userspace
