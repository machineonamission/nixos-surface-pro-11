# Battery reporting and power profiles for the Surface Pro 11.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.hardware.surfacePro11;
  sp11 = pkgs.sp11;
  profilePath = "/sys/class/platform-profile/platform-profile-0/profile";
in
{
  imports = [ ./hardware.nix ];

  options.hardware.surfacePro11.powerProfiles = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = cfg.enable;
      defaultText = lib.literalExpression "config.hardware.surfacePro11.enable";
      description = ''
        Power saver / balanced / performance profiles through
        power-profiles-daemon, backed by the Surface EC's own profiles.
      '';
    };
    maxFrequency = {
      powerSaver = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1920000;
        description = "CPU frequency ceiling in kHz for the power saver profile.";
      };
      balanced = lib.mkOption {
        type = lib.types.ints.positive;
        default = 2515200;
        example = 4012800;
        description = ''
          CPU frequency ceiling in kHz for the balanced profile. Set it to
          4012800 (the maximum, with boost) for no ceiling. The performance
          profile never has one.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        # The pack is reported twice: by the Surface EC (surface_battery,
        # BAT1) and by Qualcomm's battery manager (qcom_battmgr). The EC has
        # the pack's own gauge, serial and cycle count; the battery manager
        # has a generic QCOMMBATT01 profile and calls the pack full while the
        # EC holds it at 80%. Newer Surfaces get the same treatment in the
        # kernel (pmic_glink "Leave the battery to the EC").
        boot.blacklistedKernelModules = [ "qcom_battmgr" ];

        boot.extraModulePackages = [
          (sp11.patchedModule {
            inherit (config.boot.kernelPackages) kernel;
            name = "surface-battery";
            dir = "drivers/power/supply";
            modules = [ "surface_battery.ko" ];
            patches = [ ./patches/surface-battery-not-charging.patch ];
          })
        ];
      }

      (lib.mkIf cfg.powerProfiles.enable {
        boot.kernelModules = [ "surface_platform_profile" ];

        services.power-profiles-daemon = {
          enable = lib.mkDefault true;
          package = lib.mkDefault sp11.powerProfilesDaemon;
        };

        # The daemon looks for the profile once, at startup, and the EC's
        # device shows up on its own schedule. Wait for it a little.
        systemd.services.power-profiles-daemon.serviceConfig.ExecStartPre =
          pkgs.writeShellScript "wait-for-platform-profile" ''
            for _ in {1..50}; do
              [ -e ${profilePath} ] && exit 0
              ${pkgs.coreutils}/bin/sleep 0.2
            done
            echo "no platform profile after 10 s, starting without" >&2
          '';

        systemd.services.sp11-power-profile-cpufreq = {
          description = "Surface Pro 11 power-profile CPU frequency limits";
          after = [
            "power-profiles-daemon.service"
            "sp11-cpufreq-boost.service"
          ];
          wants = [ "power-profiles-daemon.service" ];
          wantedBy = [ "graphical.target" ];
          environment = {
            SP11_POWER_SAVER_MAX_KHZ = toString cfg.powerProfiles.maxFrequency.powerSaver;
            SP11_BALANCED_MAX_KHZ = toString cfg.powerProfiles.maxFrequency.balanced;
          };
          serviceConfig = {
            Type = "simple";
            ExecStart = "${sp11.powerProfileCpufreq}/libexec/sp11-power-profile-cpufreq --watch";
            ExecStopPost = "-${sp11.powerProfileCpufreq}/libexec/sp11-power-profile-cpufreq --restore-after-stop";
            Restart = "on-failure";
            RestartSec = "2s";
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectHome = true;
            ProtectSystem = "strict";
            ProtectControlGroups = true;
            ProtectKernelLogs = true;
            ProtectKernelModules = true;
            RestrictAddressFamilies = "AF_UNIX";
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
          };
        };
      })
    ]
  );
}
