# Experimental HDR output for the Surface Pro 11's OLED panel.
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
{
  imports = [ ./hardware.nix ];

  options.hardware.surfacePro11.hdr.enable =
    lib.mkEnableOption "the experimental msm display driver with HDR output";

  config = lib.mkIf (config.hardware.surfacePro11.enable && config.hardware.surfacePro11.hdr.enable) {
    boot.extraModulePackages = [
      (pkgs.sp11.patchedModule {
        inherit (config.boot.kernelPackages) kernel;
        name = "msm-hdr";
        dir = "drivers/gpu/drm/msm";
        modules = [ "msm.ko" ];
        patches = [ ./patches/drm-msm-dp-hdr.patch ];
      })
    ];
  };
}
