# HDR on the OLED panel

**It doesn't work yet.** With the driver on this branch Plasma offers HDR, but
turning it on gives a bright picture with colours squashed towards white. This
is what's known so far (December 2026, kernel 7.2.0-sp11-73beta1, KWin 6.8.4).

HDR lives on the `hdr` branch only, `main` doesn't have it.

## The panel

Samsung ATNA30DW01-1 (EDID `SDC` 0x4195), 2880x1920 at 120 Hz, 10 bpc.

- EDID: PQ, static metadata type 1, BT.2020 RGB, 600 nits full screen, 900 nits
  peak. Its own primaries are close to P3.
- It says it takes colorimetry in a VSC SDP (DPCD 0x2210 = 08).
- It has Intel's proprietary eDP HDR registers, version 1 (0x340 = 01), with PQ
  decoding, BT.2020, tone mapping, brightness in nits and SDP colorimetry
  (0x341 = 77).

An SDP is a small data packet sent alongside the picture. HDR needs two: the
VSC SDP says which colour space the picture is in, the HDR infoframe SDP
carries the HDR metadata.

## The driver

`hdr.enable` rebuilds `msm.ko` with:

1. `drm-msm-dp-hdr.patch`: adds the `Colorspace` and `HDR_OUTPUT_METADATA`
   connector properties and sends both SDPs. From
   [rafi67000/zenbook-a16-dkms](https://github.com/rafi67000/zenbook-a16-dkms)
   (0012 + 0013), in the version adapted by
   [FixItFoundry/zenbook-a16-linux](https://github.com/FixItFoundry/zenbook-a16-linux)
   (0332 + 0333). It gives a picture on the Zenbook A16, at 8 bpc. The Surface
   runs at 10 bpc.
2. `drm-msm-dp-hdr-no-vsc-sdp.patch`: never sends the VSC SDP to this panel,
   because it goes black with it. amdgpu does the same for two other Samsung
   panels.
3. `drm-msm-dp-hdr-test.patch`, only with `hdr.testDriver`: debugging switches
   in debugfs, described at the top of the patch.

`/sys/kernel/debug/dri/*/eDP-1/dp_color` (root) shows what the driver sends.

## Experiments

"HDR" is KWin's HDR switch (HDR infoframe SDP), "WCG" its wide colour gamut
switch (BT.2020 in the VSC SDP). The checkbox in Plasma's settings sets both.
Run numbers match the scripts and logs in [`tests/hdr`](../tests/hdr).

| run | patches | what was sent | seen |
| --- | --- | --- | --- |
| 1.1 | 1 | HDR + WCG, "prefer efficiency" | black, also at the SDR backlight level |
| 1.2 | 1 | HDR + WCG, "prefer accuracy" | black |
| 1.3 | 1 | WCG only | black |
| 1.4 | 1 | HDR only | bright, washed out |
| 2.1 | 1, 2 | HDR + WCG without the VSC SDP, "prefer efficiency" | bright, washed out |
| 2.2 | 1, 2 | same, "prefer accuracy" | same as 2.1 |
| 3.1 | 1, 2, 3 | like 2.1, SDPs flushed again on 30 frames | no change |
| 3.2 | 1, 2, 3 | HDR + WCG with the VSC SDP, flushed again on 30 frames | black |
| 3.3 | 1, 2, 3 | like 3.1, then 0x344 set to 03 (PQ + BT.2020) while running | no change |

Two notes on the logs:

- `1.log` calls 1.4 "oversaturated". That was corrected afterwards: every
  picture in this table had the same fault, colours squashed towards white.
- `2.log` is from a second, interrupted run and has no answers. The results
  above are from the first run.

## What the registers say

| | HDR only | WCG only | both |
| --- | --- | --- | --- |
| `SDP_CFG` | 00180006 | 00120006 | 001a0006 |
| `SDP_CFG2` | 1b900004 | 1b810004 | 1b910004 |
| `MISC1_MISC0` | 00000041 | 00004041 | 00004041 |

- Bit 14 of `MISC1_MISC0` tells the panel to take the colour space from the VSC
  SDP. The screen is black whenever it's set.
- Both SDPs look right in the controller's own registers (`GENERIC0` for VSC:
  BT.2020 RGB, 10 bpc; `GENERIC2` for HDR: PQ, 600 nits).
- The link is fine while the screen is black (0x202 = 77 77 01, 0x205 = 01).
- 0x344, the control register of Intel's interface, stays 00 in HDR. The panel
  never switches by itself, as far as that register shows.
- 0x200a (last PSR SDP received) is 00 in every dump. PSR is off.
- 0x300 (which graphics chip is driving the panel) is `8c fd f0`, Qualcomm, after
  boot and 00 once the panel was power cycled. The `msm` DP code never
  writes it, so it's probably left over from the firmware.

## Best guess

Not proven: **the SDPs never reach the panel.**

- Without the VSC bit, the panel doesn't hear about HDR and keeps decoding the
  signal as SDR. KWin's PQ signal puts 25% grey at 0.43, 50% at 0.58 and white
  at 0.74, which on an SDR panel looks just like this: bright and squashed
  towards white.
- With the VSC bit, the panel waits for a packet that never comes and stays
  black.

Losing only the first packet is unlikely, sending 30 more changed nothing. If
this is right, patch 2 only hides the problem.

## What to try next

1. Upstream's series,
   [drm/msm/dp: Add static HDR support for DP and eDP](https://patchwork.kernel.org/series/1182019/)
   by Xilin Wu ([v2 cover letter](https://lkml.iu.edu/2610.1/02188.html), 20
   patches). It was tested on a Yoga Slim 7x, which has the same chip, and also
   disables PSR in the panel for VSC streams. Drop patch 2 when trying it.
2. Find out whether SDPs arrive: set the VSC bit without sending the packet (if
   that's just as black, the packet makes no difference), send it without the
   bit, or send one with the PSR bit set and read 0x200a.
3. Switch the panel through Intel's registers the way i915 does
   (`intel_dp_aux_backlight.c`), before the stream starts: 0x344 with bit 0
   (PQ), bit 1 (BT.2020) and bit 4 (brightness in nits), the level at 0x354,
   content luminance at 0x346. Bit 7 makes these override the SDPs.
4. Write 0x300 after every panel power on. Intel's ID is `00 aa 01`.
5. Run at 8 bpc like the Zenbook, or send the VSC SDP with the default colour
   space instead of BT.2020.
6. Dump 0x300-0x35f on Windows with HDR on, to see what its driver sets.

## Running the tests

Boot the HDR entry (see the [README](../README.md#hdr-experimental)), then:

```bash
tests/hdr/1-which-signal.sh                 # no root
tests/hdr/2-no-vsc-sdp.sh                   # no root
tests/hdr/3-resend-and-panel-switches.sh    # hdr.testDriver = true, asks for sudo
```

They need Plasma. Each phase switches back to SDR by itself after a few seconds
and asks what you saw. Logs go to `/tmp/sp11-hdr-*.log`, set `LOG` to change
that. Run 1's results need patch 1 alone, with patch 2 in place it never sends
the VSC SDP.
