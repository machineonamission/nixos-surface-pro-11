# Hardware video decode

Works in Firefox (H.264, HEVC, VP9, AV1) through the SoC's IRIS codec. The kernel
and its device tree have everything switched on. The firmware is the only part you
have to bring: `microsoft/Denali/qcvss8380.mbn` in
`hardware.surfacePro11.firmware`.

Without it the driver logs an error at boot and video is decoded by the CPU.

## Getting qcvss8380.mbn

From Microsoft's public
[Surface Pro 11 driver MSI](https://www.microsoft.com/en-us/download/details.aspx?id=106119):

| file | sha256 |
| --- | --- |
| `SurfacePro11_ARM_Win11_26100_26.094.41119.0.msi` | `8b299016027a4a87f50cf168f69ca1fb8dedc9a0612fcd6cff89b9bc64135ec2` |
| `SurfaceUpdate/qcdx/qcvss8380.mbn` | `2e37684e8c84b7d945396da24c295c3267e97087a537386bb10ad1fa5ef85ebc` |

```bash
nix shell nixpkgs#msitools -c msiextract -C out SurfacePro11_ARM_*.msi
```

`qcvss8380_pa.mbn` next to it is a different file, not the one to use.

## Checking

```bash
nix shell nixpkgs#v4l-utils -c v4l2-ctl --list-devices   # Iris Decoder, Iris Encoder
journalctl -k -b | grep -i iris                          # no firmware or probe errors
```

Firefox: `about:support` → Media lists which codecs decode in hardware.

If the firmware isn't found, compare these two:

```bash
cat /sys/firmware/devicetree/base/soc@0/video-codec@aa00000/firmware-name; echo
ls /run/current-system/firmware/qcom/x1e80100/microsoft/Denali/
```

## History

On the earlier kernel this flake enabled the codec itself, with a device tree
overlay and a config change, after
[dwhinham/linux-sp11](https://github.com/dwhinham/linux-sp11) commit `cff543312f`.
turbineBMW's device trees do the same now.
