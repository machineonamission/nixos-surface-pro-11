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
# - The raw sink gets the Windows Dolby tuning behind an optional PipeWire
#   filter chain (LSP LV2 plugins: EQ + gain + crossover + multiband limiter +
#   thermal compressor). Its route is always kept at unity gain; with the chain
#   enabled the raw node is hidden behind the chain's limiters. The nixpkgs
#   pipewire module wires LV2_PATH for us from the config package's
#   passthru.requiredLv2Packages.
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
  sp11PipewireConfig =
    pkgs.runCommand "sp11-pipewire-config"
      {
        passthru.requiredLv2Packages = [ pkgs.lsp-plugins ];
      }
      ''
        mkdir -p $out/share/pipewire/pipewire.conf.d
        cp ${./files/50-sp11-speakers.conf} $out/share/pipewire/pipewire.conf.d/50-sp11-speakers.conf
      '';

  # WirePlumber rules are installed through configPackages: wireplumber.extraConfig
  # serializes entries as conf keys, so .source/.text would end up verbatim in
  # the output. The raw route's unity volume is always needed, including when
  # the optional filter chain is disabled.
  sp11WireplumberVolumeConfig = pkgs.runCommand "sp11-wireplumber-volume-config" { } ''
    mkdir -p $out/share/wireplumber/wireplumber.conf.d
    cp ${./files/50-sp11-speaker-volume.conf} $out/share/wireplumber/wireplumber.conf.d/50-sp11-speaker-volume.conf
  '';

  # Hide and describe the raw sink only when the filter chain is enabled.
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

    loudFilterChain =
      (lib.mkEnableOption ''
        the Windows-speaker-tuning PipeWire filter chain ("Internal speakers"
        sink with Dolby-derived EQ + protection limiters). When off you still
        get sound, straight from the raw hardware sink at unity gain
      '')
      // {
        default = true;
      };
  };

  config = lib.mkIf (config.hardware.surfacePro11.enable && cfg.enable) {
    # Speaker amplifier and sound card drivers with the SP11 patches from
    # omacom/omarchy-pkgs (linux-omarchy-aarch64 2147, 2154, 2441-2443):
    # - wsa884x: the 2S / 4 ohm current limits Windows uses instead of the
    #   1S / 8 ohm defaults, and recovery when an amplifier faults (without it
    #   that speaker stays dead until a reboot).
    # - x1e80100: speaker volume ceiling 84/12 instead of 81/6, which
    #   Surface11-HiFi.conf asks for. Only the digital part (+3 dB) is audible:
    #   "PA Volume" doesn't change the output while the compander is on
    #   (measured with the microphones, 1 to 6 is the same level).
    boot.extraModulePackages =
      let
        patched =
          args:
          pkgs.sp11.patchedModule (
            args
            // {
              inherit (config.boot.kernelPackages) kernel;
              # One touches both drivers, so both builds get the whole series.
              patches = [
                ./patches/wsa884x-1-pa-recovery-2s-profile.patch
                ./patches/x1e80100-1-speaker-volume-ceiling.patch
                ./patches/wsa884x-x1e80100-2-all-denali.patch
                ./patches/wsa884x-3-pa-fault-loop.patch
                ./patches/wsa884x-4-keep-supply-config.patch
              ];
            }
          );
      in
      [
        (patched {
          name = "snd-soc-wsa884x";
          dir = "sound/soc/codecs";
          modules = [ "snd-soc-wsa884x.ko" ];
        })
        (patched {
          name = "snd-soc-x1e80100";
          dir = "sound/soc/qcom";
          modules = [ "snd-soc-x1e80100.ko" ];
        })
      ];

    services.pipewire = {
      enable = true;
      alsa.enable = true;
      pulse.enable = true;
      # The chain and the rules that hide its raw target are both or neither.
      # The raw route's unity-gain rule is always installed below.
      configPackages = lib.optionals cfg.loudFilterChain [ sp11PipewireConfig ];
      wireplumber.configPackages = [
        noSuspendConfig
        sp11WireplumberVolumeConfig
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
