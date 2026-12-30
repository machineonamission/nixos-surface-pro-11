# Hardware video decode (IRIS / Venus) — design & status

**Status: designed + implemented in-module, NOT yet verified live.** Needs the
vendor-signed `qcvss8380.mbn` blob in the private firmware package (supplied
via `hardware.surfacePro11.firmware`), then a kernel rebuild + switch, then
`v4l2-ctl --list-devices` should show "Iris Decoder"/"Iris Encoder" nodes.

## What the IRIS is

Snapdragon X Elite (X1E80100) has **two** video codec blocks:

- **Venus** (`venus-core.ko` etc.) — built as modules in the sp11 kernel, but
  there is no Venus node in the X1E80100 DT; it's the older-generation IP and
  is *not* what the X1 series uses. Ignore it.
- **IRIS** (`drivers/media/platform/qcom/iris/`) — the VPU3x/VPU4x family
  codec actually present on X1E80100. Node: `iris: video-codec@aa00000` in
  `arch/arm64/boot/dts/qcom/hamoa.dtsi` (the X1E80100 SoC dtsi in the sp11
  tree; `x1e80100-microsoft-denali-oled.dts` includes it). Currently
  `status = "disabled"` in the dtsi, with an upstream comment: firmware is
  vendor-signed, enable only where signed bytes are available.

## Why no driver patch is needed

- The 7.2.0-sp11 tree already ships the full iris driver. The only blocker in
  the kernel config is `# CONFIG_VIDEO_QCOM_IRIS is not set` →
  `overlay.nix`'s `kernelConfig` flips it to `=m` via `substitute`.
- The DT node's compatible list is `"qcom,x1e80100-iris", "qcom,sm8550-iris"`.
  The driver's `of_match_table` has no `x1e80100-iris` entry (neither in our
  7.2 tree nor dwhinham's 7.3.4), so the node binds via the **sm8550-iris**
  fallback. Verified the platform data fits the node exactly:
  - `sm8550_clk_table` = `iface` / `core` / `vcodec0_core` — matches the
    node's `clock-names`.
  - `sm8550_clk_reset_table` = `{ "bus" }` — matches `reset-names = "bus"`.
  - (`x1p42100_data` would NOT fit: it requires a fourth `vcodec0_bse` clock
    the node doesn't have. Do not alias to x1p42100.)
- dwhinham/linux-sp11 (the Arch SP11 kernel where decode demonstrably works)
  does exactly this, no driver patch: commit `cff543312f`
  "arm64: dts: qcom: x1-denali: Enable IRIS video codec" is a 6-line DT change
  (`&iris { firmware-name = "qcom/x1e80100/microsoft/Denali/qcvss8380.mbn";
  status = "okay"; };`). His commit message shows the result: `video0` =
  "Iris Decoder" with H264/HEVC/VP9/AV01 output formats, `video1` =
  "Iris Encoder" with H264/HEVC.
- The omarchy repo's `media: iris: Add support for mahua platform` patch
  series is for the X1P42100-family ("mahua") platform with extra clocks and a
  7.3-era platform-file layout — **not needed and not applicable** to our
  7.2 tree via the sm8550 fallback.

## What this repo implements

1. `overlay.nix` → `kernelConfig`: `CONFIG_VIDEO_QCOM_IRIS=m`.
2. `modules/hardware.nix` → `hardware.deviceTree.overlays` entry
   `sp11-iris-video`: DT overlay targeting `/soc@0/video-codec@aa00000`
   (the live DTB path, verified at
   `/sys/firmware/devicetree/base/soc@0/video-codec@aa00000`) setting
   `status = "okay"` + `firmware-name =
   "qcom/x1e80100/microsoft/Denali/qcvss8380.mbn"`. Gated on
   `cfg.firmware != null` so firmware-less setups don't get a failing probe.
3. Firmware path resolution: the driver does
   `of_property_read_string_index(..., "firmware-name", ...)` →
   `request_firmware()` (iris_firmware.c:85-98); NixOS udev serves firmware
   from `/run/current-system/firmware`, so the blob must land at
   `lib/firmware/qcom/x1e80100/microsoft/Denali/qcvss8380.mbn` inside the
   firmware package (i.e. `microsoft/Denali/qcvss8380.mbn` in the private
   sp11-firmware repo, which the parent module copies to
   `qcom/x1e80100/microsoft/`).

## Obtaining qcvss8380.mbn

From the Microsoft Surface Pro 11 UEFI/firmware MSI
(`SurfacePro11_ARM_Win11_26100_26.094.41119.0` and successors; sha256 of the
26.094.41119.0 file: `c214e486ea667d09766e5dbbd56442f40b6bff689dd910365c6a015a62a68c9a`).
Unpack with `msiextract`/`cabextract`; the blob is under one of the Qualcomm
firmware CABs next to `qcadsp8380.mbn` etc. The **camera** blob
(`CAMERA_ICP.mbn`) ships in the same MSI — do one download for both phases.

## Verification checklist (after firmware lands + rebuild)

```bash
v4l2-ctl --list-devices                       # → Iris Decoder (/dev/video0), Iris Encoder (/dev/video1)
dmesg | grep -i iris                          # firmware loaded, no probe errors
v4l2-ctl -d /dev/video0 --info --list-formats-out   # H264/HEVC/VP9/AV01
# Firefox: about:support → "HW_DECODING" / VA-API/DMABUF for H264+VP9+AV1
```

If the probe dies with a firmware error despite the blob being present, check
`ls /run/current-system/firmware/qcom/x1e80100/microsoft/Denali/` and the
firmware-name property in the effective DTB:
`cat /sys/firmware/devicetree/base/soc@0/video-codec@aa00000/firmware-name`.
