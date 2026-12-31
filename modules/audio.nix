# Surface Pro 11 audio: UCM2 profile + WirePlumber + PipeWire filter chain.
#
# How it fits together (all pieces verified live on a MelTab1, Dec 2026):
# - The card registers via the AudioReach topology (hardware module) but has
#   no ALSA UCM profile upstream → PipeWire shows "Dummy Output". The
#   pkgs.sp11.ucm overlay adds the rootfs UCM confs + a DMI match to the
#   x1e80100 conf.d dispatcher; ALSA_CONFIG_UCM2 points every alsa-lib
#   process at that tree (the env var REPLACES the ucm2 search dir).
# - WSA884x amps fail to resume from SoundWire suspend (silent playback after
#   idle) → the speaker node must never suspend (noSuspendConfig below).
# - The raw sink gets the Windows Dolby tuning behind a PipeWire filter chain
#   (LSP LV2 plugins: EQ + gain + crossover + multiband limiter + thermal
#   compressor); the raw node is hidden from pickers but kept at unity gain
#   behind the chain's limiters. The nixpkgs pipewire module wires LV2_PATH
#   for us from the config package's passthru.requiredLv2Packages.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.hardware.surfacePro11.audio;
  inherit (pkgs.sp11) ucm;

  # The Dolby-derived filter chain (self-contained: loads
  # libpipewire-module-filter-chain itself, flags=nofail, so a broken chain
  # can't take PipeWire down).
  sp11PipewireConfig = pkgs.runCommand "sp11-pipewire-config" {
    passthru.requiredLv2Packages = [ pkgs.lsp-plugins ];
  } ''
    mkdir -p $out/share/pipewire/pipewire.conf.d
    cp ${./files/50-sp11-speakers.conf} $out/share/pipewire/pipewire.conf.d/50-sp11-speakers.conf
  '';

  # WirePlumber rules (hide raw sink + unity route volume). Raw conf files go
  # in through configPackages: wireplumber.extraConfig serializes its entries
  # as conf keys, so .source/.text would end up verbatim in the output.
  sp11WireplumberConfig = pkgs.runCommand "sp11-wireplumber-config" { } ''
    mkdir -p $out/share/wireplumber/wireplumber.conf.d
    cp ${./files/51-sp11-speakers.conf} $out/share/wireplumber/wireplumber.conf.d/51-sp11-speakers.conf
  '';

  # Never idle-suspend the hardware speaker PCM. The filter chain links to it
  # passively, so it would suspend a few seconds after playback stops, and
  # the 7.3 port kernel carries no fix for the amps failing to come back.
  noSuspendConfig = pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/52-sp11-speaker-no-suspend.conf" ''
    monitor.alsa.rules = [
      {
        matches = [
          { node.name = "alsa_output.platform-sound.HiFi__Speaker__sink" }
        ]
        actions = {
          update-props = { session.suspend-timeout-seconds = 0 }
        }
      }
    ]
  '';
in
{
  imports = [ ./hardware.nix ];

  options.hardware.surfacePro11.audio = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = config.hardware.surfacePro11.enable;
      defaultText = lib.literalExpression "config.hardware.surfacePro11.enable";
      description = "Enable the SP11 audio stack (UCM overlay + WirePlumber + filter chain).";
    };

    loudFilterChain = (lib.mkEnableOption ''
      the Windows-speaker-tuning PipeWire filter chain ("Internal speakers"
      sink with Dolby-derived EQ + protection limiters). When off you still
      get sound, straight from the raw hardware sink at whatever volume the
      sink route has
    '') // { default = true; };
  };

  config = lib.mkIf (config.hardware.surfacePro11.enable && cfg.enable) {
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      pulse.enable = true;
      # Both or neither: the WirePlumber rules hide the raw sink, which would
      # leave no speakers to pick without the chain in front of it.
      configPackages = lib.optionals cfg.loudFilterChain [ sp11PipewireConfig ];
      wireplumber.configPackages = [
        noSuspendConfig
      ]
      ++ lib.optionals cfg.loudFilterChain [ sp11WireplumberConfig ];
    };

    # Realtime scheduling for PipeWire; without it the filter chain runs at
    # normal priority and can crackle under load.
    security.rtkit.enable = lib.mkDefault true;

    # ALSA_CONFIG_UCM2 replaces the entire ucm2 search path, so pipewire /
    # wireplumber / any alsa-lib consumer must see it. environment.sessionVariables
    # covers interactive + PAM login sessions; the explicit serviceConfig.Environment
    # is the belt-and-braces for the systemd user manager's units.
    environment.sessionVariables.ALSA_CONFIG_UCM2 = "${ucm}/share/alsa/ucm2";

    systemd.user.services = {
      pipewire.serviceConfig.Environment = [ "ALSA_CONFIG_UCM2=${ucm}/share/alsa/ucm2" ];
      pipewire-pulse.serviceConfig.Environment = [ "ALSA_CONFIG_UCM2=${ucm}/share/alsa/ucm2" ];
      wireplumber.serviceConfig.Environment = [ "ALSA_CONFIG_UCM2=${ucm}/share/alsa/ucm2" ];
    };
  };
}
