# nixos-surface-pro-11

NixOS support for the **Microsoft Surface Pro 11** (Snapdragon X Elite
X1E80100, codename "Denali"): kernel, boot, firmware wiring, audio, cameras,
video decode, IR face unlock, battery, power profiles and ambient light sensor.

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
| `audio.enable` | follows `enable` | patched speaker amplifier + sound card drivers, UCM profile, WirePlumber rule that keeps the amps awake, rtkit. See [Speakers](#speakers) |
| `audio.loudFilterChain` | `true` | "Internal speakers" sink: EQ + limiters rebuilt from the Windows Dolby tuning, in front of the raw speaker sink; when disabled, use the raw sink at unity gain |
| `camera.enable` | follows `enable` | front + rear cameras in PipeWire: libcamera with IMX681 support, IR sensor hidden from pickers |
| `faceUnlock.enable` | `false` | [facelock](https://github.com/tyvsmith/facelock) on the IR camera, for the Plasma lock screen |
| `powerProfiles.enable` | follows `enable` | power saver / balanced / performance through power-profiles-daemon, see [Battery and power profiles](#battery-and-power-profiles) |
| `powerProfiles.maxFrequency.{powerSaver,balanced}` | `1920000`, `2515200` | CPU frequency ceiling of those profiles, in kHz |
| `sensors.config` | `null` | Microsoft's sensor configuration. Switches on the ambient light sensor |

`nixosModules.{hardware,audio,camera,face,power,sensors}` are available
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

## Speakers

**Reboot after the first switch to a version with the patched drivers.** The
ALSA profile asks for gains that only the patched `snd-soc-x1e80100` accepts.
Until it is loaded, the speakers don't come up.

The "Internal speakers" sink makes real audio 2 to 6 dB louder than the raw
one (measured in LUFS; quiet material gains the most), and the patched drivers
add another 3 dB. Don't judge it by a single test tone: a 440 Hz sine falls in
one of the most limited bands and comes out quieter than raw.

The limiters in `modules/files/50-sp11-speakers.conf` are what protects the
speakers, because Linux doesn't run the DSP's speaker protection here. Their
ceilings are Windows' own, and they belong to the amplifier gain:

- `SpkrLeft/Right PA Volume` 0 to 12 all mean -6 dB, the amplifier's lowest
  gain. 13 to 31 go up to +21 dB in 1.5 dB steps. The dB values ALSA shows are
  wrong. Our driver stops at 12.
- [Upstream](https://github.com/turbineBMW/surface-pro-11-omarchy) runs 27
  (+15 dB) with ceilings 3 to 20 dB lower, a thermal compressor and the DSP's
  speaker protection. Those ceilings at our gain protect nothing and make the
  speakers sound hollow. Take all of it or none of it.

Unlike upstream's, the bass and low mid limiters here have automatic level
regulation on: without it they distorted loud sines by about 10%.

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

## Status

Tested on hardware: boot, Wi-Fi, Bluetooth, touch + pen, speakers + mics,
suspend, cpufreq boost, both cameras, video decode in Firefox (see
[docs/video-decode.md](docs/video-decode.md)), face unlock, battery, power
profiles, ambient light sensor (also after suspend).

**Missing:** HDR, hardware camera ISP, charge limit, Flex Keyboard Bluetooth
pairing, gyroscope and accelerometer, GPU load in KDE's System Monitor.

[docs/hardware-notes.md](docs/hardware-notes.md) collects smaller quirks (pen in
Wine, colour banding, silent speakers, no KVM) and describes `contrib/`: a GPU
plugin patch for System Monitor and a Surface-style touch keyboard, neither
ported to NixOS yet.

The HDR attempt so far (driver patches, test scripts, results) is on the
[`hdr` branch](https://github.com/machineonamission/nixos-surface-pro-11/tree/hdr).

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
- turbineBMW's [omarchy packages](https://github.com/turbineBMW/surface-pro-11-omarchy): audio tuning, face unlock
- [omacom/omarchy-pkgs](https://github.com/omacom/omarchy-pkgs): speaker amplifier and volume patches (`linux-omarchy-aarch64`)
- [dwhinham/linux-sp11](https://github.com/dwhinham/linux-sp11): IRIS device tree enablement
- [linux-msm/audioreach-topology](https://github.com/linux-msm/audioreach-topology): sound topology
