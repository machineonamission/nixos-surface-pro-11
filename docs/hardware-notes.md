# Hardware notes

Quirks and leftovers from running this tablet on Arch Linux before this flake
existed (2026-10 to 2026-12, kernels 7.3.4 to 7.3.6). Each entry says whether it
was seen on NixOS too.

## Display

- Panel: Samsung (EDID `SDC 16789`), 10 bit, DCI-P3, HDR10, 600/900 nits.
- **Panel self-refresh is off** (`msm.psr_enabled=1` turns it on). It gave a
  garbled green screen on Arch with an early `linux-omarchy`. turbineBMW has used
  it daily since 2026-11-09 and measured 3.92 W instead of 4.62 W on an idle
  desktop, so it's worth another try.
- **Colour banding after boot**: started with the 7.3.4 kernel on Arch. Any mode
  change fixes it until the next boot, e.g. 120 Hz → 60 Hz → 120 Hz in the
  display settings. Not checked on this flake's kernel.
- Displays on a USB4 dock don't work on any X1E machine.

## Speakers

If playback looks fine but is silent, the amplifiers failed to resume. The
kernel log then has `SWR bus clsh`, `Parity error`, `Test fail for port` or
`ASoC error (-5) at __soc_pcm_open`. On the old kernel restarting PipeWire could
cause it too. Omarchy's kernel has patches that keep the amplifiers awake and
recover from bus clashes, so seeing it there is a kernel bug.

To get the sound back without a reboot, switch the sound card's profile off, wait
ten seconds, and switch it on again:

```bash
card=$(wpctl status | awk '/Built-in Audio/ {gsub(/[^0-9]/, "", $2); print $2; exit}')
wpctl set-profile "$card" 0; sleep 10; wpctl set-profile "$card" 1
```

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
- The `camss-icp` kernel driver. Omarchy's kernel has it, and the hardware module
  keeps it from loading at boot, because it has to start with the camera.

Starting either camera resets the infrared camera's links, as it does here.

## Virtual machines

There is no `/dev/kvm` (NixOS too): the firmware starts Linux in EL1, without
the hypervisor level. Only slow, fully emulated VMs work.

## Battery suddenly at 0 %

Now and then the battery reads 0 % for a moment, and Plasma shows "Battery
Critical (0% Remaining)" with a 60 second countdown to hibernation. The battery
itself is fine.

The countdown stops by itself as soon as the charge reads normally again. When
it runs out, Plasma (6.8.4) only hibernates if the tablet is unplugged and still
reads as critical. So a short dip does nothing, but one of over a minute on
battery would. Cancel stops it either way.

**Omarchy's kernel** (`qcom-battmgr-bat`): seen once, on battery at 97 %, for six
seconds. Nothing in the kernel log. UPower recorded 0 %, a rate of 0 W and
8.65 V, and afterwards the design capacity read 50 Wh instead of 51.48 Wh. So the
battery firmware probably answered with placeholder values for a moment.
`qcom_battmgr` passes on whatever it gets, so the fix would be a plausibility
check in that driver, upstream.

**The old kernel** (`BAT1`, the Surface EC's driver): mostly when left plugged in
at 100 %, and it lasted until the charger was replugged. One read had timed out:

```
power_supply BAT1: driver failed to report `present' property: -110
```

UPower (1.91.6) takes that for a removed battery. Whether both have the same
cause isn't known.

To see it happen: `udevadm monitor --kernel --property
--subsystem-match=power_supply` prints every battery reading the kernel
announces, `journalctl -k --grep 'failed to report'` shows timeouts.

## Missing sensors

Gyroscope and accelerometer never worked on Arch either. Only the light sensor
did.

## Not taken from Omarchy

In `pkgbuilds/microsoft-surface-pro-11-support/` of turbineBMW's repo, but not in
this flake:

- `surface-pro-11-flex-*`: pairs the Flex Keyboard over Bluetooth while it's
  attached and reconnects it. The kernel side is there.
- `surface-pro-11-pen-pair`, `-pen-forget`: pairs the Slim Pen for its button.
- `surface-pro-11-charge-hold`: switches off the EC's own 80% hold, so that only
  the limit set in Linux counts.
- `surface-pro-11-battery-info`: the battery's cycle count, which otherwise reads 0.
- `surface-pro-11-brightness-sync`: external monitors follow the brightness keys.

Every `*-sleep` hook in there is picked up automatically.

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
