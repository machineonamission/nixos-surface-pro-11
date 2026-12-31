# nixos-surface-pro-11

NixOS support for the **Microsoft Surface Pro 11** (Snapdragon X Elite
X1E80100, codename "Denali"): kernel, boot, firmware wiring, audio, cameras,
video decode, IR face unlock, battery, power profiles, ambient light sensor and
experimental HDR.

Developed and tested on one machine, an OLED X1E80100 model. The LCD
(X1P64100) model boots a different device tree, see
[Other models](#other-models).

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

The kernel is not in any binary cache: the first build compiles it.

## Options

All under `hardware.surfacePro11`:

| option | default | what it does |
| --- | --- | --- |
| `enable` | `false` | sp11 kernel (7.2.0-sp11-73beta1, turbineBMW's port), device tree + systemd-boot wiring, initrd modules, AudioReach topology, WCN7850 board firmware, Bluetooth address fixup, cpufreq boost, iptsd (touch + pen) |
| `firmware` | `null` | your private package with the non-redistributable firmware. Also switches on the IRIS video codec |
| `audio.enable` | follows `enable` | UCM profile, WirePlumber rule that keeps the speaker amps awake, rtkit |
| `audio.loudFilterChain` | `true` | "Internal speakers" sink: EQ + limiters rebuilt from the Windows Dolby tuning, in front of the raw speaker sink |
| `camera.enable` | follows `enable` | front + rear cameras in PipeWire: libcamera with IMX681 support, IR sensor hidden from pickers |
| `faceUnlock.enable` | `false` | [facelock](https://github.com/tyvsmith/facelock) on the IR camera, for the Plasma lock screen |
| `powerProfiles.enable` | follows `enable` | power saver / balanced / performance through power-profiles-daemon, see [Battery and power profiles](#battery-and-power-profiles) |
| `powerProfiles.maxFrequency.{powerSaver,balanced}` | `1920000`, `2515200` | CPU frequency ceiling of those profiles, in kHz |
| `sensors.config` | `null` | Microsoft's sensor configuration. Switches on the ambient light sensor |
| `hdr.enable` | `false` | experimental display driver with HDR output, doesn't work yet, see [HDR](#hdr-experimental) |
| `hdr.testDriver` | `false` | adds debugging switches to it, for [the tests](docs/hdr.md) |

`nixosModules.{hardware,audio,camera,face,power,sensors,hdr}` are available
separately.

## Firmware (not redistributable)

The GPU, DSPs and video codec need firmware signed by Microsoft, which this
flake cannot ship. Without it the system boots, but the panel stays dark
(`warnings` will nag you). Provide:

```nix
hardware.surfacePro11.firmware = pkgs.runCommand "sp11-firmware" { } ''
  mkdir -p $out/lib/firmware/qcom/x1e80100
  cp -r ${./microsoft} $out/lib/firmware/qcom/x1e80100/microsoft
  chmod -R a+rX $out
'';
```

with this layout:

```
microsoft/qcdxkmsuc8380.mbn          GPU
microsoft/Denali/qcadsp8380.mbn      audio DSP
microsoft/Denali/adsp_dtb.mbn        its device tree (adsp_dtbs.elf in the MSI)
microsoft/Denali/qccdsp8380.mbn      compute DSP
microsoft/Denali/cdsp_dtb.mbn        its device tree (cdsp_dtbs.elf in the MSI)
microsoft/Denali/qcvss8380.mbn       video codec
```

They come from Microsoft's
[Surface Pro 11 driver MSI](https://www.microsoft.com/en-us/download/details.aspx?id=106119),
unpacked with `msiextract` (nixpkgs: `msitools`). Keep the result in a
**private** repo.

The test machine runs the audio DSP and video codec files from MSI
`26.094.41119.0`. Its GPU and compute DSP files come from an older
installation and have different hashes than that MSI's; the newer ones are
untested here.

## Cameras

Apps have to use PipeWire. The raw `/dev/video*` nodes are not webcams.

- Firefox: `media.webrtc.camera.allow-pipewire = true`
- Chromium/Electron: `--enable-features=WebRtcPipeWireCamera`

Processing is libcamera's software ISP, without a calibrated colour matrix.
Qualcomm's hardware ISP
([turbineBMW/qualcomm-isp](https://github.com/turbineBMW/qualcomm-isp)) is not
packaged: it needs more kernel patches and tuning data from the Windows driver.

## Face unlock

After enabling and rebooting once, enroll in front of the camera:

```bash
sudo facelock enroll --user <you> --label primary
```

Then turn on Face in Plasma's screen locking settings (needs Plasma 6.8). It
covers the lock screen only: sudo and the login screen keep asking for the
password, which is also what unlocks KWallet.

`facelock setup`, upstream's installer, is switched off: the module already did
its job.

## Battery and power profiles

The battery comes from the Surface EC (`BAT1`). Qualcomm's `qcom_battmgr` is
blacklisted: it reports the same pack a second time, with a generic profile and
a wrong charge level. The EC holds the battery at 80% when the tablet spends a
lot of time plugged in (Windows' smart charging); it then shows as not charging.

Power profiles set the EC's own profile and cap the CPU: 1.92 GHz for power
saver, 2.52 GHz for balanced, none for performance (4.01 GHz, 3.42 GHz on the
first four cores).

## Ambient light sensor

The sensor belongs to the audio DSP, which wants Microsoft's configuration
files: `SurfaceUpdate/prosnscfgcrd/` from the same MSI as the firmware. Keep
them private too, and point the module at the directory:

```nix
hardware.surfacePro11.sensors.config = ./prosnscfgcrd;
```

`monitor-sensor --light` shows the readings.

## HDR (experimental)

The OLED panel does HDR10, but the `msm` display driver can't switch it on yet.
`hdr.enable` swaps in a driver with a backported patch until
[upstream's version](https://patchwork.kernel.org/series/1182019/) lands. It
drives the only screen, so put it in a boot entry of its own first:

```nix
specialisation.hdr.configuration.hardware.surfacePro11.hdr.enable = true;
```

Then turn HDR on in Plasma's display settings. **It doesn't work yet:** the
picture is bright but washed out. [docs/hdr.md](docs/hdr.md) has everything
found out so far and what to try next.

## Status

Tested on hardware: boot, Wi-Fi, Bluetooth, touch + pen, speakers + mics,
suspend, cpufreq boost, both cameras, video decode in Firefox (see
[docs/video-decode.md](docs/video-decode.md)), battery, power profiles, ambient
light sensor.

**Not tested on hardware yet:** enrolling and recognising a face (the daemon
runs), suspend with the light sensor on.

**Doesn't work yet:** HDR, see [docs/hdr.md](docs/hdr.md).

**Missing:** hardware camera ISP, charge limit, Flex Keyboard Bluetooth pairing.

### Black screen at boot, everything else running

The GPU's IOMMU waits for the `gpucc_x1e80100` clock driver. If that isn't
loaded before the kernel's deferred probe timeout, the GPU and the panel fail
for the rest of that boot. The hardware module loads it in the initrd and
raises the timeout, so keep both if you override `boot.initrd.kernelModules`
or `boot.kernelParams` with `mkForce`.

### Other models

`hardware.deviceTree.name` defaults to the OLED board
(`qcom/x1e80100-microsoft-denali-oled.dtb`). The kernel also builds
`qcom/x1p64100-microsoft-denali.dtb` for the LCD model. Setting it is the
obvious first step there, but nobody has tried this flake on one.

## Sources

- [turbineBMW/surface-pro-11-linux](https://github.com/turbineBMW/surface-pro-11-linux): kernel port + userspace fixes, including the light sensor and power profiles (MIT)
- [rafi67000/zenbook-a16-dkms](https://github.com/rafi67000/zenbook-a16-dkms) and [FixItFoundry/zenbook-a16-linux](https://github.com/FixItFoundry/zenbook-a16-linux): the HDR patch (GPL-2.0)
- turbineBMW's [omarchy packages](https://github.com/turbineBMW/surface-pro-11-omarchy): audio tuning, face unlock
- [dwhinham/linux-sp11](https://github.com/dwhinham/linux-sp11): IRIS device tree enablement
- [linux-msm/audioreach-topology](https://github.com/linux-msm/audioreach-topology): sound topology
