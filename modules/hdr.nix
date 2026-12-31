# Experimental HDR output for the Surface Pro 11's OLED panel.
#
# DOESN'T WORK YET: turning HDR on gives a bright, washed out picture. Findings
# and next steps are in docs/hdr.md.
#
# The panel does HDR10 (PQ, BT.2020, 900 nits peak), but the msm display
# driver has no way to switch it on, so desktops only offer SDR. This rebuilds
# the driver with a backported patch that adds it. Upstream is working on the
# same thing: https://patchwork.kernel.org/series/1182019/
#
# It replaces the driver behind the only screen, so try it in a
# specialisation first:
#   specialisation.hdr.configuration.hardware.surfacePro11.hdr.enable = true;
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.hardware.surfacePro11;
in
{
  imports = [ ./hardware.nix ];

  options.hardware.surfacePro11.hdr = {
    enable = lib.mkEnableOption "the experimental msm display driver with HDR output";

    testDriver = lib.mkEnableOption ''
      debugging switches in the HDR display driver: root can read and write the
      panel's registers and change which packets are sent, through
      /sys/kernel/debug/dri/*/eDP-1/dp_hdr_test. tests/hdr/3-*.sh needs it
    '';
  };

  config = lib.mkIf (cfg.enable && cfg.hdr.enable) {
    boot.extraModulePackages = [
      (pkgs.sp11.patchedModule {
        inherit (config.boot.kernelPackages) kernel;
        name = "msm-hdr";
        dir = "drivers/gpu/drm/msm";
        modules = [ "msm.ko" ];
        patches = [
          ./patches/drm-msm-dp-hdr.patch
          # The OLED panel goes black without it
          ./patches/drm-msm-dp-hdr-no-vsc-sdp.patch
        ]
        ++ lib.optional cfg.hdr.testDriver ./patches/drm-msm-dp-hdr-test.patch;
      })
    ];
  };
}
