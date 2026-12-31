# Ambient light sensor for the Surface Pro 11 (automatic brightness).
#
# TCS3430 -> sensor firmware on the ADSP -> QRTR -> libssc -> iio-sensor-proxy.
# hexagonrpcd hands the DSP its sensor configuration, which is Microsoft's and
# not redistributable: it's the prosnscfgcrd/ directory of the Surface Pro 11
# driver MSI, supplied through hardware.surfacePro11.sensors.config.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.hardware.surfacePro11.sensors;
  sp11 = pkgs.sp11;
  stateDir = "surface-pro-11-sensors";
  root = "/var/lib/${stateDir}/root";

  # Lay out the tree hexagonrpcd serves. Done at start rather than in the
  # store because the DSP writes its registry next to the configuration, and
  # because it only accepts the configuration together with the SoC ID and
  # revision of the machine it runs on.
  prepare = pkgs.writeShellScript "sp11-sensors-prepare" ''
    set -euo pipefail
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.findutils
      ]
    }
    config=${cfg.config}
    root=${root}

    rm -rf "$root/sensors/config" "$root/socinfo"
    mkdir -p "$root/sensors/config" "$root/sensors/persist/registry" "$root/socinfo"
    find "$config/" -maxdepth 1 -type f \
      \( -name '*.json' -o -name json.lst -o -name '*.bin' -o -name '*.pb' \) \
      -exec install -m0600 -t "$root/sensors/config" {} +
    tr -d '\r' < "$config/sns_reg_config" > "$root/sensors/sns_reg.conf"

    # One line each, like their sysfs counterparts.
    for f in hw_platform platform_subtype platform_subtype_id platform_version; do
      printf '%s\n' "$(tr -d '\r\n' < "$config/$f")" > "$root/socinfo/$f"
    done
    for f in soc_id revision; do
      printf '%s\n' "$(tr -d '\n' < "/sys/devices/soc0/$f")" > "$root/socinfo/$f"
    done

    # An empty calibration record crashes the DSP's sensor process.
    find "$root/sensors/persist" -name color_calibration.bin -size 0 -delete
  '';
in
{
  imports = [ ./hardware.nix ];

  options.hardware.surfacePro11.sensors.config = lib.mkOption {
    type = lib.types.nullOr lib.types.path;
    default = null;
    example = lib.literalExpression ''"''${mySp11Firmware}/sensors"'';
    description = ''
      Microsoft's sensor configuration: the `SurfaceUpdate/prosnscfgcrd`
      directory of the Surface Pro 11 driver MSI. Setting it turns on the
      ambient light sensor, `null` leaves it off. Not redistributable, so it
      isn't in this flake.
    '';
  };

  config = lib.mkIf (config.hardware.surfacePro11.enable && cfg.config != null) {
    hardware.sensor.iio = {
      enable = true;
      package = lib.mkDefault sp11.iioSensorProxy;
    };

    systemd.services.sp11-sensors = {
      description = "Surface Pro 11 sensor configuration for the ADSP";
      # Started by the DSP's device node, so a DSP that never comes up can't
      # hold up the boot. (iio-sensor-proxy's udev rule tags the node.)
      wantedBy = [ "dev-fastrpc\\x2dadsp.device" ];
      bindsTo = [ "dev-fastrpc\\x2dadsp.device" ];
      after = [ "dev-fastrpc\\x2dadsp.device" ];
      before = [ "iio-sensor-proxy.service" ];
      unitConfig.ConditionFirmware = "device-tree-compatible(microsoft,denali)";
      serviceConfig = {
        Type = "simple";
        ExecStartPre = prepare;
        ExecStart = "${sp11.hexagonrpc}/bin/hexagonrpcd -f /dev/fastrpc-adsp -d adsp -s -R ${root}";
        Restart = "on-failure";
        RestartSec = 2;
        StateDirectory = stateDir;
        UMask = "0077";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        ProtectControlGroups = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectClock = true;
        RestrictAddressFamilies = "AF_UNIX";
        RestrictRealtime = true;
        MemoryDenyWriteExecute = true;
      };
    };

    systemd.services.iio-sensor-proxy.serviceConfig = {
      # Finding no sensor is a clean exit, so only retry on failure.
      Restart = "on-failure";
      RestartSec = 2;
      TimeoutStopSec = 10;
    };

    # Once anything has read the light sensor, the ADSP keeps sending samples
    # until iio-sensor-proxy exits, and each one wakes the SoC out of suspend.
    # So stop it for the night; its clients reconnect after resume.
    systemd.services.sp11-sensors-sleep = {
      description = "Stop the light sensor across suspend";
      before = [ "sleep.target" ];
      wantedBy = [ "sleep.target" ];
      unitConfig.StopWhenUnneeded = true;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${config.systemd.package}/bin/systemctl stop iio-sensor-proxy.service";
        ExecStop = "${config.systemd.package}/bin/systemctl start --no-block iio-sensor-proxy.service";
      };
    };
  };
}
