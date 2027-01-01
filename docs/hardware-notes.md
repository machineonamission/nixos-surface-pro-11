# Hardware notes

Quirks and leftovers from running this tablet on Arch Linux before this flake
existed (2026-10 to 2026-12, kernels 7.3.4 to 7.3.6). Each entry says whether it
was seen on NixOS too.

## Display

- Panel: Samsung (EDID `SDC 16789`), 10 bit, DCI-P3, HDR10, 600/900 nits.
- **Don't set `msm.psr_enabled=1`**: garbled green screen (Arch).
- **Colour banding after boot**: started with the 7.3.4 kernel on Arch. Any mode
  change fixes it until the next boot, e.g. 120 Hz → 60 Hz → 120 Hz in the
  display settings. Not checked on this flake's kernel.
- Displays on a USB4 dock don't work on any X1E machine.

## Speakers

If playback looks fine but is silent, the amplifiers failed to resume. The
kernel log then has `SWR bus clsh`, `Parity error`, `Test fail for port` or
`ASoC error (-5) at __soc_pcm_open`. That's why the module never lets the
speakers idle-suspend. Seeing it after a system suspend is a kernel bug.

## Pen in Wine

Wine's Wintab reads the pen from `/dev/hidraw*`, which only root can open.
Not part of the module, because it lets everyone in `input` read the pen:

```nix
services.udev.extraRules = ''
  SUBSYSTEM=="hidraw", SUBSYSTEMS=="hid", KERNELS=="001C:045E:0C83*", MODE="0660", GROUP="input"
'';
```

## Cameras

- Kamoso opens the raw V4L2 nodes instead of PipeWire, and can block the camera
  for everything else ("Device or resource busy").
- Chromium only honours the last `--enable-features` switch, so put all
  features in one comma-separated list. Equibop reads its switches from
  `~/.config/equibop-flags.conf`.
- "Can't access your microphone or camera" can simply mean the microphone is
  muted: `wpctl set-mute @DEFAULT_AUDIO_SOURCE@ 0`.

### Hardware ISP

It worked on Arch at about 30 fps with turbineBMW's `linux-omarchy` kernel and
[qualcomm-isp](https://github.com/turbineBMW/qualcomm-isp). What it needs:

- `CAMERA_ICP.mbn` from the driver MSI, in
  `qcom/x1e80100/microsoft/Denali/` of the firmware package.
- Board data, generated from the MSI with `preparation/prepare.py` (front
  `imx681`, rear `--sensor ov13858`), in
  `/var/lib/qualcomm-isp/assets/surface-pro-11-denali-oled{,-rear}`.
- A system worker socket and a user publisher service per camera, a
  suspend hook, and the user in the `video` group (needs a reboot).
- The `camss-icp` kernel patches, which this flake's kernel doesn't have.

Starting either camera resets the infrared camera's links, as it does here.

## Virtual machines

There is no `/dev/kvm` (NixOS too): the firmware starts Linux in EL1, without
the hypervisor level. Only slow, fully emulated VMs work.

## Missing sensors

Gyroscope and accelerometer never worked on Arch either. Only the light sensor
did.

## Not ported yet: `contrib/`

Both worked on Arch and aren't wired into the modules.

### `ksystemstats-msm-adreno-gpu.patch`

Shows the GPU in KDE's System Monitor, which otherwise only knows PCI cards.
Usage and memory come from `/proc/*/fdinfo`, the frequency from the
`3d00000.gpu` devfreq node, the temperature from the hottest `gpuss-*` zone.

It applies cleanly to ksystemstats 6.8.4, but hasn't been built here. Only the
GPU plugin changes, so loading a patched copy through `QT_PLUGIN_PATH` in
`plasma-ksystemstats.service` avoids rebuilding anything else in Plasma.

### `touch-keyboard/`

A Plasma Keyboard layout modelled on the Surface Flex Keyboard: Esc, F keys,
sticky Ctrl/Alt/Win, arrows, an emoji picker and a dictation key.

- Plasma Keyboard is the only on-screen keyboard that works here, because KWin
  only speaks `input_method_v1`. Squeekboard, wvkbd and Onboard need others.
- That protocol drops modifiers, so the layout sends key combinations through
  `sp11-key` and ydotool.
- `sp11-dictate` recognises speech offline with Vosk
  (`vosk-model-small-en-us-0.15`) and types it with ydotool. Vosk isn't in
  nixpkgs.
- `sp11-plasma-keyboard` starts the keyboard with the layout and goes back to
  the stock one if the layout breaks.
- Never `pkill plasma-keyboard`: KWin doesn't restart it until the next login.
- `make-symbols.py` regenerates `symbols.qml` from the stock layout, and has to
  run again after Plasma Keyboard updates.

**`install.sh` and the scripts still have Arch's `/usr` paths.** Use them as a
reference, don't run them on NixOS.
