# Surface Pro 11 (Snapdragon X Elite X1E80100, codename "Denali") core
# support: sp11 kernel, boot wiring, firmware, and platform services.
#
# The non-redistributable firmware blobs (GPU secure fw, ADSP/CDSP images +
# DTBs) are NOT in this flake — supply them via hardware.surfacePro11.firmware
# from your own fetch. Without them the panel/GPU/DSPs won't come up
# (you get a warning, not a build error).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.hardware.surfacePro11;
  sp11 = pkgs.sp11;
in
{
  options.hardware.surfacePro11 = {
    enable = lib.mkEnableOption ''
      Microsoft Surface Pro 11 (X1E80100 "Denali") support: custom sp11 kernel,
      DTB booting, firmware and platform services
    '';

    firmware = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      example = lib.literalExpression "myPrivateSp11Firmware";
      description = ''
        Package providing the non-redistributable Denali firmware blobs under
        `lib/firmware/qcom/x1e80100/microsoft/` (adsp_dtb/cdsp_dtb .mbn +
        .dtbmbn, qcadsp8380/qccdsp8380, qcdxkmsuc8380.mbn,
        Denali/qcvss8380.mbn for video codec). These are
        extracted from Microsoft's Surface Pro 11 firmware updates; fetch
        them yourself (or point at a private mirror of proven-good bytes).
        `null` warns instead — the device boots but the panel/GPU/DSPs stay
        dead.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    boot.kernelPackages = lib.mkDefault sp11.kernel;

    # Boot: systemd-boot + EFI stub; the OLED Denali DTB is installed on the
    # ESP and referenced from every boot entry.
    boot.loader.systemd-boot.enable = lib.mkDefault true;
    boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;
    hardware.deviceTree.name = lib.mkDefault "qcom/x1e80100-microsoft-denali-oled.dtb";

    # Hardware video decode/encode: enable the IRIS node (disabled in the SoC
    # dtsi because its firmware is vendor-signed) and point it at the Denali
    # qcvss8380.mbn blob. The node's compatible list falls back to
    # "qcom,sm8550-iris", which the in-tree 7.2 iris driver matches with
    # platform data that exactly fits the node's clocks/resets — no driver
    # patch needed (this mirrors Dale Whinham's proven one-line DT enable on
    # dwhinham/linux-sp11, commit cff543312f). Gated on the firmware package
    # being supplied so firmware-less setups don't get a failing probe at boot.
    # See docs/video-decode.md for the full analysis.
    #
    # The root `compatible` is NOT optional: nixpkgs' apply_overlays.py skips
    # (build log line only, no error) every overlay whose compatible doesn't
    # intersect the DTB's. "microsoft,denali" matches the OLED and LCD boards.
    hardware.deviceTree.filter = lib.mkDefault "x1*-microsoft-denali*.dtb";
    hardware.deviceTree.overlays = lib.optionals (cfg.firmware != null) [
      {
        name = "sp11-iris-video";
        dtsText = ''
          /dts-v1/;
          /plugin/;

          / {
            compatible = "microsoft,denali";

            fragment@0 {
              target-path = "/soc@0/video-codec@aa00000";
              __overlay__ {
                status = "okay";
                firmware-name = "qcom/x1e80100/microsoft/Denali/qcvss8380.mbn";
              };
            };
          };
        '';
      }
    ];

    # turbineBMW scripts/install.sh's exact cmdline (minus quiet/splash).
    # clk_ignore_unused/pd_ignore_unused are legacy from the dwhinham era and
    # deliberately NOT set (audited out in their repo).
    boot.kernelParams = [
      "loglevel=7"
      "systemd.tpm2_wait=false"
      "efi_pstore.pstore_disable=0"
      "mem_sleep_default=deep"
      "cpufreq.default_governor=schedutil"
      # Default is 10 s, which expires around switch-root, just as udev loads
      # the display/GPU clock drivers off the real root. See gpucc below.
      "deferred_probe_timeout=60"
    ];

    boot.supportedFilesystems = [ "xfs" ];

    # Opt out of nixpkgs' default initrd module list: our kernel is a 7.3-rc
    # snapshot whose config predates some 7.2-final additions (xhci_pci_prom21
    # is in the defaults for kernel >= 7.2 but CONFIG_USB_XHCI_PCI_PROM21 does
    # not exist in this tree). The initrd also needs the TCSRCC clock
    # controller that the Qualcomm PCIe PHY (and the 1bf8000/1c08000 root
    # ports) consume for their clock-parent chain: modules.dep has no idea DT
    # phandle clock providers exist, so the coldplug-computed set silently
    # omits tcsrcc, the PHY defers forever, and the NVMe controller never
    # enumerates. turbineBMW's ISO MODULES= and dwhinham's build.sh both load
    # tcsrcc-x1e80100 first for the same reason.
    #
    # gpucc is the same trap for the screen: the GPU's IOMMU (3da0000.iommu,
    # builtin arm-smmu) waits for it, and if it isn't there before the
    # deferred probe timeout the IOMMU fails for good with -110, adreno fails
    # with -19, and msm takes the panel down with it: no /dev/dri/card*, black
    # screen. Loaded from the real root it was a coin flip per boot
    # (12.5-14 s vs a ~12.7 s timeout). turbineBMW's initcpio preloads it too.
    boot.initrd.includeDefaultModules = false;
    boot.initrd.availableKernelModules = [
      "tcsrcc_x1e80100"
      "gpucc_x1e80100"
      "phy_qcom_qmp_pcie"
      "nvme"
      "usb_storage"
      "uas"
    ];
    boot.initrd.kernelModules = [
      "tcsrcc_x1e80100"
      "gpucc_x1e80100"
      "phy_qcom_qmp_pcie"
    ];

    # turbineBMW's config has CONFIG_TCG_CRB unset (the SP11's TPM is an SPI
    # CR50 secure element, not a TPM2 CRB device), so the tpm-crb module can
    # never exist. nixpkgs' systemd initrd unconditionally wants it on
    # aarch64 (tpm2.nix) — Arch masks tpm2.target for the same reason.
    boot.initrd.systemd.tpm2.enable = false;

    hardware.enableRedistributableFirmware = lib.mkDefault true;
    hardware.firmware = [
      sp11.audioTopology
      sp11.ath12kBoard
    ]
    ++ lib.optionals (cfg.firmware != null) [ cfg.firmware ];

    warnings = lib.optionals (cfg.firmware == null) [
      ''
        hardware.surfacePro11.firmware is null: the non-redistributable Denali
        blobs (GPU firmware, ADSP/CDSP images + DTBs) are missing. The system
        will boot, but the panel, GPU and DSP subsystems will not work. Set
        hardware.surfacePro11.firmware to a package providing
        lib/firmware/qcom/x1e80100/microsoft/.
      ''
    ];

    # WCN7850 comes up as an *unconfigured* HCI controller: its public address
    # must be written from the MacAddressEmulationAddress-* EFI variable before
    # bluetoothd starts (port of turbineBMW's rootfs unit).
    systemd.services.sp11-bluetooth-address = {
      description = "Configure Surface Pro 11 Bluetooth public address";
      after = [ "sys-subsystem-bluetooth-devices-hci0.device" ];
      before = [ "bluetooth.service" ];
      wantedBy = [ "bluetooth.target" ];
      path = [ pkgs.bluez ]; # btmgmt
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        CapabilityBoundingSet = "CAP_NET_ADMIN";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        RestrictAddressFamilies = "AF_BLUETOOTH AF_UNIX";
      };
      script = "${sp11.bluetoothAddress}/bin/sp11-bluetooth-address hci0";
    };

    # The 7.3 port enables boost support; without this the performance profile
    # tops out at 2515200 kHz instead of 3417600 (rootfs sp11-cpufreq-boost).
    systemd.services.sp11-cpufreq-boost = {
      description = "Enable cpufreq boost (SP11 7.3 port kernel only)";
      wantedBy = [ "multi-user.target" ];
      unitConfig.ConditionKernelVersion = "*-sp11-73*";
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "/bin/sh -ec 'echo 1 > /sys/devices/system/cpu/cpufreq/boost; [ \"$(cat /sys/devices/system/cpu/cpufreq/boost)\" = 1 ]'";
        ExecStop = "/bin/sh -c 'echo 0 > /sys/devices/system/cpu/cpufreq/boost'";
      };
    };

    # Touch + stylus over HID-over-SPI. nixpkgs' services.iptsd works on this
    # hardware (stock iptsd on Arch today); if the pen dies after resume, the
    # rootfs ships sp11-iptsd@.service + 70-sp11-iptsd.rules + a suspend hook.
    services.iptsd.enable = lib.mkDefault true;
  };
}
