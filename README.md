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

The kernel is not in any binary cache: the first build compiles it, on the
tablet itself or another aarch64 machine.

## Options

All under `hardware.surfacePro11`:

| option | default | what it does |
| --- | --- | --- |
| `enable` | `false` | Omarchy's kernel with the Surface Pro 11 patches, device tree + systemd-boot wiring, initrd modules, WCN7850 board firmware, Bluetooth address fixup, cpufreq boost, iptsd (touch + pen), sleep fixes |
| `firmware` | `null` | your private package with the non-redistributable firmware. Also switches on the IRIS video codec |
| `audio.enable` | follows `enable` | ALSA profile, speaker protection in the DSP, Windows' speaker tuning as a PipeWire filter chain, rtkit. See [Speakers](#speakers) |
| `camera.enable` | follows `enable` | front + rear cameras in PipeWire: libcamera with IMX681 support, IR sensor hidden from pickers |
| `faceUnlock.enable` | `false` | [facelock](https://github.com/tyvsmith/facelock) on the IR camera, for the Plasma lock screen |
| `powerProfiles.enable` | follows `enable` | power saver / balanced / performance through power-profiles-daemon, see [Battery and power profiles](#battery-and-power-profiles) |
| `powerProfiles.maxFrequency.{powerSaver,balanced}` | `1920000`, `2515200` | CPU frequency ceiling of those profiles, in kHz |
| `sensors.config` | `null` | Microsoft's sensor configuration. Switches on the ambient light sensor |

`nixosModules.{hardware,audio,camera,face,power,sensors}` are available
separately.

## Where everything comes from

This flake mostly wires up what others maintain. Nearly all of it is
turbineBMW's work, read from two inputs:

| input | what we take from it |
| --- | --- |
| [`sp11-omarchy`](https://github.com/turbineBMW/surface-pro-11-omarchy) | the kernel (version, source hash, patches, config), device trees, ALSA profile, speaker protection and tuning, camera rules, sleep hooks, face unlock patches |
| [`sp11-linux`](https://github.com/turbineBMW/surface-pro-11-linux) | patches for libcamera, hexagonrpc, libssc and power-profiles-daemon, Bluetooth address script |

`nix flake update sp11-omarchy` brings a new kernel when he has one, and
nothing else to edit. The build stops with a message if his recipe changes
shape, if a patch doesn't apply cleanly or if an initrd driver is gone. If a new
kernel doesn't boot, pick the previous generation in the boot menu.
To update it from your own flake, independently of this one:

```nix
sp11-omarchy = { url = "github:turbineBMW/surface-pro-11-omarchy"; flake = false; };
surface-pro-11.inputs.sp11-omarchy.follows = "sp11-omarchy";
```

### When Linux catches up

Every piece can go by itself:

| piece | where | drop it when |
| --- | --- | --- |
| kernel | `kernel/`, `boot.kernelPackages` in `modules/hardware.nix` | a nixpkgs kernel runs this tablet. You can set `boot.kernelPackages` from your own config to try one |
| device trees | `hardware.deviceTree.dtbSource` in `modules/hardware.nix` | that kernel's own `x1e80100-microsoft-denali-oled.dtb` is good enough |
| kernel parameters, initrd modules | `modules/hardware.nix` | `nixos-generate-config` finds the SSD's drivers by itself |
| Wi-Fi board file | `ath12kBoard` in `overlay.nix` | linux-firmware picks the right entry for this tablet |
| speaker protection topology | `speakerProtectionTopology` in `overlay.nix` | linux-firmware's topology has SPv5 |
| ALSA profile | `ucm` in `overlay.nix` | alsa-ucm-conf has one with the same gains and feedback. Newer versions have a profile without them |
| speaker tuning | `speakerChain` in `overlay.nix` | never, probably: without it the speakers lack bass protection |
| libcamera, sensor, power profile patches | `overlay.nix` | each project has released them |

The kernel, the ALSA profile, the topology and the speaker tuning depend on
each other. `modules/audio.nix` explains how.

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

The setup is turbineBMW's: the amplifiers run at +15 dB like in Windows, and
two things keep that safe.

- The "Internal speakers" sink is a PipeWire filter chain made from Windows'
  Dolby tuning: EQ, a limiter per frequency band, and a slow limiter against
  heat. His simulation at full volume gives 0.49 mm of cone travel (limit
  0.75 mm) and 95 °C (limit 105 °C).
- The audio DSP runs Qualcomm's speaker protection behind it, with the
  amplifiers' voltage and current feedback. He hasn't confirmed that its
  temperature limit works.

So don't play into `alsa_output.platform-sound.HiFi__Speaker__sink` directly
at high volume, and **don't raise the limiters' ceilings**. They belong to the
amplifier gain: `SpkrLeft/Right PA Volume` 27 is +15 dB, one step is 1.5 dB,
and everything below 13 is -6 dB.

Two changes are ours (`speakerChain` in `overlay.nix`). The chain shows up in
Plasma's volume applet, and the five lower limiters use automatic level
regulation: without it they distorted loud sines by 10 to 25%, with it by less
than 0.5%.

The kernel plays nothing at all unless the ALSA profile switches the feedback
on. If the speakers stay silent, look for `ENOLINK` or `-67` in
`journalctl -k`.

## Cameras

Apps have to use PipeWire. The raw `/dev/video*` nodes are not webcams.

- Firefox: `media.webrtc.camera.allow-pipewire = true`
- Chromium/Electron: `--enable-features=WebRtcPipeWireCamera`

Processing is libcamera's software ISP, without a calibrated colour matrix.
Qualcomm's hardware ISP
([turbineBMW/qualcomm-isp](https://github.com/turbineBMW/qualcomm-isp)) is not
packaged. The kernel has its driver, but it also needs tuning data from the
Windows driver.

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

The battery comes from Qualcomm's battery manager and has a charge limit, in
Plasma's power settings. The Surface EC also has a limit of its own: it holds
the battery at 80% when the tablet spends a lot of time plugged in (Windows'
smart charging), whatever Linux asks for.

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

Tested on hardware with Omarchy's kernel (7.3.8-10.2): boot, Wi-Fi, Bluetooth,
touch + pen, speakers with the DSP protection running, mics, cpufreq boost, all
three cameras, H.264 decoding with ffmpeg (see
[docs/video-decode.md](docs/video-decode.md)), face unlock, battery, power
profiles, ambient light sensor, and a short suspend with the lid.

**Not tested with it yet:** a longer suspend, video decoding in Firefox (worked
on the previous kernel), USB-C displays and their sound, the charge limit.

**Known problem:** the battery can read 0 % for a few seconds, see
[docs/hardware-notes.md](docs/hardware-notes.md#battery-suddenly-at-0-).

**Missing:** HDR, hardware camera ISP, gyroscope and accelerometer, GPU load in
KDE's System Monitor, and the parts of turbineBMW's support package listed in
[docs/hardware-notes.md](docs/hardware-notes.md#not-taken-from-omarchy) (Flex
Keyboard and Slim Pen pairing, among others).

The same file collects smaller quirks (pen in Wine, colour banding, silent
speakers, no KVM) and describes `contrib/`: a GPU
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
(`qcom/x1e80100-microsoft-denali-oled.dtb`). `qcom/x1p64100-microsoft-denali.dtb`
is for the LCD model and gets built too. Setting it is the
obvious first step there, but nobody has tried this flake on one.

## Sources

- turbineBMW: [Omarchy on the Surface Pro 11](https://github.com/turbineBMW/surface-pro-11-omarchy)
  and [surface-pro-11-linux](https://github.com/turbineBMW/surface-pro-11-linux), see
  [Where everything comes from](#where-everything-comes-from)
- [omacom/omarchy-pkgs](https://github.com/omacom/omarchy-pkgs): `linux-omarchy`, the kernel his is based on
- [dwhinham/linux-sp11](https://github.com/dwhinham/linux-sp11): first working video decode
