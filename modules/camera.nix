# Surface Pro 11 cameras (front IMX681, rear OV13858) through PipeWire.
#
# The sp11 kernel exposes both sensors on the CAMSS graph and libcamera's
# "simple" pipeline handler + software ISP turns them into normal PipeWire
# cameras ("Built-in Front/Back Camera"). This module adds the parts upstream
# libcamera lacks for this device: IMX681 support, and hiding the IR sensor.
#
# Apps must use the PipeWire camera path, the raw /dev/video* CAMSS nodes are
# not webcams:
#   Firefox:           media.webrtc.camera.allow-pipewire = true
#   Chromium/Electron: --enable-features=WebRtcPipeWireCamera
#
# The hardware ISP (turbineBMW/qualcomm-isp) is a different, much bigger stack:
# extra camss-icp kernel patches, CAMERA_ICP.mbn, and per-unit tuning data
# extracted from the Windows driver. Not packaged here.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.hardware.surfacePro11.camera;

  # The VD55G0 IR sensor is monochrome and useless without its illuminator:
  # keep it out of camera pickers. facelock opens its V4L2 node directly
  # (modules/face.nix), so this doesn't affect face unlock.
  wireplumberConfig = pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/50-sp11-cameras.conf" ''
    monitor.libcamera.rules = [
      {
        matches = [
          { api.libcamera.path = "/base/soc@0/cci@ac15000/i2c-bus@0/camera@60" }
        ]
        actions = {
          update-props = { device.disabled = true }
        }
      }
    ]
  '';
in
{
  imports = [ ./hardware.nix ];

  options.hardware.surfacePro11.camera.enable = lib.mkOption {
    type = lib.types.bool;
    default = config.hardware.surfacePro11.enable;
    defaultText = lib.literalExpression "config.hardware.surfacePro11.enable";
    description = ''
      Enable the SP11 camera setup: libcamera with IMX681 (front camera)
      support for the PipeWire and WirePlumber services, and the infrared
      sensor hidden from camera pickers.
    '';
  };

  config = lib.mkIf (config.hardware.surfacePro11.enable && cfg.enable) {
    services.pipewire = {
      enable = true;
      package = lib.mkDefault pkgs.sp11.pipewire;
      wireplumber = {
        package = lib.mkDefault pkgs.sp11.wireplumber;
        configPackages = [ wireplumberConfig ];
      };
    };
  };
}
