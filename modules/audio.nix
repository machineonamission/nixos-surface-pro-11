# Surface Pro 11 audio. The parts come from turbineBMW's support package
# (overlay.nix, "Audio") and only work together:
#
# - The kernel plays nothing unless the ALSA profile (UCM) also turns on the
#   amplifiers' voltage and current feedback, which the DSP's speaker
#   protection works with.
# - The DSP runs that protection when the speakerProtectionTopology firmware
#   is there. It is the second safety net.
# - The first is the filter chain, his rebuild of the Windows tuning: EQ, a
#   limiter per band, a slow limiter against heat. Its ceilings are made for
#   the amplifier gain the profile sets (+15 dB).
#
# That's why the chain can't be switched off on its own: the bare speaker sink
# would play at +15 dB with nothing but the DSP in between.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.hardware.surfacePro11.audio;
  inherit (pkgs) sp11;
  # Replaces alsa-lib's whole profile directory.
  ucmEnvironment.ALSA_CONFIG_UCM2 = "${sp11.ucm}/share/alsa/ucm2";
in
{
  imports = [
    ./hardware.nix
    (lib.mkRemovedOptionModule [ "hardware" "surfacePro11" "audio" "loudFilterChain" ] ''
      The filter chain is always on now: it limits what the speakers get, and the
      amplifiers run too loud to go without.
    '')
  ];

  options.hardware.surfacePro11.audio.enable = lib.mkOption {
    type = lib.types.bool;
    default = config.hardware.surfacePro11.enable;
    defaultText = lib.literalExpression "config.hardware.surfacePro11.enable";
    description = "Enable the SP11 audio stack (ALSA profile, speaker protection, speaker tuning).";
  };

  config = lib.mkIf (config.hardware.surfacePro11.enable && cfg.enable) {
    hardware.firmware = [ sp11.speakerProtectionTopology ];

    services.pipewire = {
      enable = true;
      alsa.enable = true;
      pulse.enable = true;
      configPackages = [ sp11.speakerChain ];
      wireplumber.configPackages = [ sp11.speakerRules ];
    };

    # Realtime scheduling for PipeWire; without it the filter chain runs at
    # normal priority and can crackle under load.
    security.rtkit.enable = lib.mkDefault true;

    # For everything that talks to ALSA itself, and for the services, which
    # don't get the session's variables.
    environment.sessionVariables = ucmEnvironment;
    systemd.user.services = lib.genAttrs [ "pipewire" "pipewire-pulse" "wireplumber" ] (_: {
      environment = ucmEnvironment;
    });
  };
}
