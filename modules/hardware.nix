# Surface Pro 11 (Snapdragon X Elite X1E80100, codename "Denali") core
# support: kernel, boot wiring, firmware, and platform services.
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
      Microsoft Surface Pro 11 (X1E80100 "Denali") support: Omarchy's kernel,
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
    # ESP and referenced from every boot entry. Omarchy builds the device trees
    # apart from the kernel, so they don't come from boot.kernelPackages.
    boot.loader.systemd-boot.enable = lib.mkDefault true;
    boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;
    hardware.deviceTree = {
      enable = lib.mkDefault true;
      dtbSource = lib.mkDefault sp11.deviceTrees;
      name = lib.mkDefault "qcom/x1e80100-microsoft-denali-oled.dtb";
    };

    boot.kernelParams = [
      # What Omarchy boots every Snapdragon laptop with.
      "clk_ignore_unused"
      "pd_ignore_unused"
      "arm64.nopauth"
      "iommu.passthrough=0" # the config defaults to passthrough
      "systemd.tpm2_wait=false"

      # Ours. Kernel crash logs end up in /var/lib/systemd/pstore:
      "efi_pstore.pstore_disable=0"
      # The default of 10 s expires around switch-root, just as udev loads the
      # display and GPU clock drivers from the real root. See gpucc below.
      "deferred_probe_timeout=60"
    ];

    boot.supportedFilesystems = [ "xfs" ];

    # What the SSD needs to show up. Nothing computes this for us: the modules
    # depend on each other through the device tree, which neither modules.dep
    # nor the initrd builder look at, and one missing clock or regulator driver
    # leaves the PCIe port waiting for good. The list is Omarchy's for
    # Snapdragon laptops (install/hardware/qualcomm/initramfs.sh), plus the
    # clock controllers and PCIe parts, which mkinitcpio adds by itself.
    #
    # gpucc is the same trap for the screen: the GPU's IOMMU waits for it, and
    # if it isn't there before the deferred probe timeout, the IOMMU fails for
    # good and msm takes the panel down with it.
    boot.initrd.kernelModules = [
      "gcc_x1e80100"
      "tcsrcc_x1e80100"
      "gpucc_x1e80100"
      "pinctrl_x1e80100"
      "qnoc_x1e80100"
      "phy_qcom_qmp_pcie"
      "fixed" # regulators switched by a pin, like the SSD's 3.3 V
      "spmi_pmic_arb"
      "qcom_spmi_pmic"
      "pinctrl_spmi_gpio"
      "qcom_spmi_regulator"
      "i2c_qcom_geni"
      "gpi"
      "nvmem_qfprom"
      "nvmem_qcom_spmi_sdam"
      "qcom_hwspinlock"
      "smp2p"
      "qcom_aoss"
      "pwrseq_pcie_m2"
      "pci_pwrctrl_pwrseq"
      "nvme"
    ];
    boot.initrd.availableKernelModules = {
      # For booting from USB, which nobody has tried.
      dwc3_qcom = true;
      usb_storage = true;
      uas = true;
      # On NixOS' default list, but for AMD chipsets and not in this kernel. The
      # initrd build stops at modules it can't find.
      xhci_pci_prom21 = lib.mkForce false;
    };

    hardware.enableRedistributableFirmware = lib.mkDefault true;
    hardware.firmware = [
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

    # Boost is off at boot; without it the performance profile tops out at
    # 2515200 kHz instead of 3417600 (rootfs sp11-cpufreq-boost).
    systemd.services.sp11-cpufreq-boost = {
      description = "Enable cpufreq boost";
      wantedBy = [ "multi-user.target" ];
      unitConfig.ConditionPathExists = "/sys/devices/system/cpu/cpufreq/boost";
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "/bin/sh -ec 'echo 1 > /sys/devices/system/cpu/cpufreq/boost; [ \"$(cat /sys/devices/system/cpu/cpufreq/boost)\" = 1 ]'";
        ExecStop = "/bin/sh -c 'echo 0 > /sys/devices/system/cpu/cpufreq/boost'";
      };
    };

    # Touch + stylus over HID-over-SPI. Restarted around sleep by a hook below.
    services.iptsd.enable = lib.mkDefault true;

    # turbineBMW's sleep hooks: restart iptsd, wake on the lid only when it was
    # closed, restore the charge limit and the Flex Keyboard's touchpad mode.
    environment.etc = lib.mapAttrs' (
      name: hook: lib.nameValuePair "systemd/system-sleep/${name}" { source = "${hook}/libexec/${name}"; }
    ) sp11.sleepHooks;

    # Two things that wake a sleeping Snapdragon laptop for nothing: the Wi-Fi
    # card, and the DSP's message for every percent of battery. From Omarchy's
    # install/hardware/qualcomm/sleep-wakeups.sh.
    services.udev.extraRules = ''
      ACTION=="add|bind|change", SUBSYSTEM=="pci", ATTR{vendor}=="0x17cb", ATTR{class}=="0x028000", ATTR{power/wakeup}="disabled", ATTR{../power/wakeup}="disabled"
      ACTION=="add|change", SUBSYSTEM=="wakeup", ATTR{device/rpmsg_name}=="lpass", ATTR{device/power/wakeup}="disabled"
    '';

    # Only for the hardware camera ISP, which loads it by hand.
    boot.blacklistedKernelModules = [ "qcom_camss_icp" ];
  };
}
