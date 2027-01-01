# pkgs.sp11: everything built from turbineBMW's two source trees, for the
# modules in this flake to use. Both are plain source trees (flake = false).
{ sp11-linux, sp11-omarchy }:
final: prev:
let
  inherit (final) lib;
  sp11 = sp11-linux;

  omarchyKernel = import ./kernel { inherit sp11-omarchy; } final;

  # One of his packages' source directories. Copied out of the input, so
  # commits elsewhere in his repo don't rebuild what uses it.
  omarchyPackage =
    name:
    builtins.path {
      inherit name;
      path = "${sp11-omarchy}/pkgbuilds/${name}";
    };
  support = omarchyPackage "microsoft-surface-pro-11-support";
  face = omarchyPackage "surface-pro-11-face";
in
{
  sp11 = {
    source = sp11;

    # See kernel/default.nix.
    inherit (omarchyKernel) kernel kernelSource deviceTrees;

    # ── Audio ───────────────────────────────────────────────────────
    #
    # All from his support package, see modules/audio.nix for how the parts
    # depend on each other.

    # Tells the DSP to run Qualcomm's speaker protection (SPv5) on what it
    # plays. linux-firmware only has the plain topology, which the kernel
    # falls back to when this one is missing.
    speakerProtectionTopology =
      final.runCommand "sp11-speaker-protection-topology"
        {
          nativeBuildInputs = [ final.alsa-utils ]; # alsatplg
          topology = "X1E80100-Microsoft-Surface-Pro-11-spv5";
        }
        ''
          mkdir -p $out/lib/firmware/qcom/x1e80100
          alsatplg -c ${support}/$topology.conf -o $out/lib/firmware/qcom/x1e80100/$topology-tplg.bin
        '';

    # Full ucm2 tree + his SP11 profile, because ALSA_CONFIG_UCM2 replaces the
    # whole search directory. alsa-lib looks for a file named after the card
    # first, so the links also win over a profile alsa-ucm-conf may get later.
    ucm = final.runCommand "alsa-ucm2-sp11" { } ''
      ucm=$out/share/alsa/ucm2
      mkdir -p $ucm
      cp -aL ${final.alsa-ucm-conf}/share/alsa/ucm2/. $ucm/
      chmod -R u+w $ucm
      install -Dm644 -t $ucm/Qualcomm/surface-pro-11 \
        ${support}/MICROSOFT-Surface-Pro-11.conf ${support}/Surface11-HiFi.conf
      for name in X1E80100-Microsoft-Surface-Pro-11 \
        MicrosoftCorporation-MicrosoftSurfacePro11thEdition-124I00117T000M0000000F0; do
        ln -s ../../Qualcomm/surface-pro-11/MICROSOFT-Surface-Pro-11.conf $ucm/conf.d/x1e80100/$name.conf
      done
    '';

    # His speaker tuning as a PipeWire filter chain, with two changes of ours.
    # Both are skipped when the file no longer looks like they expect: the
    # chain works without them.
    speakerChain =
      final.runCommand "sp11-speaker-chain"
        {
          passthru.requiredLv2Packages = [ final.lsp-plugins ];
        }
        ''
          conf=$out/share/pipewire/pipewire.conf.d/50-surface-pro-11-speakers.conf
          install -Dm644 ${support}/50-surface-pro-11-speakers.conf $conf

          # Filter chains count as virtual devices, which Plasma's volume applet
          # hides, and this one is the only way to the speakers.
          sed -i 's/^\( *\)media\.class = Audio\/Sink$/&\n\1node.virtual = false/' $conf
          grep -q 'node.virtual = false' $conf || echo "WARNING: node.virtual not set"

          # The bass and low mid limiters follow the waveform itself and distort
          # it by 10 to 25 % near their ceilings. Automatic level regulation does
          # the slow part of the work and a softer knee the rest: below 0.5 %,
          # with the same ceilings.
          sed -i '/name = lim[1-5] /{n;s/alr = 0  knee = 1\.0 /alr = 1  alr_at = 20.0  alr_rt = 300.0  knee = 2.0 /}' $conf
          [ "$(grep -c 'alr = 1 ' $conf)" = 5 ] || echo "WARNING: limiters unchanged"
        '';

    # Unity gain for the raw speaker sink, which also gets hidden behind the
    # chain. The other file hides the infrared camera.
    speakerRules = final.runCommand "sp11-speaker-rules" { } ''
      install -Dm644 -t $out/share/wireplumber/wireplumber.conf.d ${support}/51-surface-pro-11-speakers.conf
    '';
    cameraRules = final.runCommand "sp11-camera-rules" { } ''
      install -Dm644 -t $out/share/wireplumber/wireplumber.conf.d ${support}/50-surface-pro-11-cameras.conf
    '';

    # ── Sleep ───────────────────────────────────────────────────────
    #
    # Every sleep hook from his support package, by name without the -sleep.
    # Each checks for the hardware it is about and does nothing without it.
    sleepHooks = lib.listToAttrs (
      map
        (
          file:
          let
            name = lib.removeSuffix "-sleep" file;
          in
          lib.nameValuePair name (
            final.runCommand name
              {
                nativeBuildInputs = [ final.makeWrapper ];
                buildInputs = [
                  final.bash
                  final.python3
                ];
              }
              ''
                install -Dm755 ${support}/${file} $out/libexec/${name}
                patchShebangs --host $out/libexec
                wrapProgram $out/libexec/${name} --prefix PATH : ${
                  lib.makeBinPath [
                    final.coreutils
                    final.gawk
                    final.gnugrep
                    final.systemd
                  ]
                }
              ''
          )
        )
        (
          lib.filter (lib.hasSuffix "-sleep") (
            lib.attrNames (builtins.readDir "${sp11-omarchy}/pkgbuilds/microsoft-surface-pro-11-support")
          )
        )
    );

    # WCN7850 (WiFi7) board-2.bin in linux-firmware carries many board configs;
    # the ath12k loader on this machine wants the matching one as board.bin,
    # extracted with QCA's bdencoder.
    ath12kBoard = final.stdenvNoCC.mkDerivation {
      pname = "sp11-ath12k-board";
      version = "20261219";
      nativeBuildInputs = [ final.python3 ];
      src = final.fetchurl {
        url = "https://raw.githubusercontent.com/qca/qca-swiss-army-knife/f2164085920540f4ecbfa0b12959918c601724b6/tools/scripts/ath12k/ath12k-bdencoder";
        hash = "sha256-hzn/GVo7nZmuBpuBsEZUcf928w03cgANq+kaUlGmeYA=";
      };
      buildCommand = ''
        mkdir -p $out/lib/firmware/ath12k/WCN7850/hw2.0
        python3 $src --extract ${final.linux-firmware}/lib/firmware/ath12k/WCN7850/hw2.0/board-2.bin
        mv 'bus=pci,vendor=17cb,device=1107,subsystem-vendor=17cb,subsystem-device=3378,qmi-chip-id=2,qmi-board-id=255.bin' \
          $out/lib/firmware/ath12k/WCN7850/hw2.0/board.bin
        find "$out" -exec touch --date=2000-01-01 {} +
      '';
    };

    # Port of rootfs/usr/local/libexec/sp11-bluetooth-address.
    bluetoothAddress = final.runCommand "sp11-bluetooth-address" { } ''
      mkdir -p $out/bin
      substitute ${sp11}/rootfs/usr/local/libexec/sp11-bluetooth-address $out/bin/sp11-bluetooth-address \
        --replace '#!/bin/bash' '#!${final.bash}/bin/bash'
      chmod +x $out/bin/sp11-bluetooth-address
    '';

    # ── Cameras ─────────────────────────────────────────────────────
    #
    # Stock libcamera already streams both cameras (simple pipeline handler +
    # software ISP) but doesn't know the front IMX681: no sensor delays, no
    # gain model, no tuning file, so auto-exposure guesses. These are
    # turbineBMW's three patches; the third only adds the tuning file under
    # the pre-0.8 path (ipa/simple → ipa/softisp), so it's installed by hand.
    #
    # Deliberately NOT an override of the top-level `libcamera`/`pipewire`:
    # that would rebuild every pipewire dependent (all of Plasma). Only the
    # two daemons that open cameras use these, see modules/camera.nix.
    libcamera = final.libcamera.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        "${sp11}/userspace/libcamera/0001-libcamera-camera_sensor_properties-Add-IMX681.patch"
        "${sp11}/userspace/libcamera/0002-libipa-camera_sensor_helper-Add-IMX681.patch"
      ];
      postPatch = (old.postPatch or "") + ''
        cp ${sp11}/rootfs/usr/share/libcamera/ipa/simple/imx681.yaml src/ipa/softisp/data/
        substituteInPlace src/ipa/softisp/data/meson.build \
          --replace-fail "'uncalibrated.yaml'," "'imx681.yaml', 'uncalibrated.yaml',"
      '';
    });
    pipewire = final.pipewire.override { inherit (final.sp11) libcamera; };
    wireplumber = final.wireplumber.override { inherit (final.sp11) pipewire; };

    # ── Light sensor ────────────────────────────────────────────────
    #
    # The colour/light sensor hangs off the ADSP, not off an I2C bus Linux can
    # see. hexagonrpcd serves the DSP its sensor configuration, libssc reads
    # the result, iio-sensor-proxy hands it to the desktop. Patches and pins
    # are turbineBMW's; see modules/sensors.nix.

    # The DSP generates a registry on first start and has to be able to write it.
    hexagonrpc = final.hexagonrpc.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        "${sp11}/userspace/hexagonrpc/0001-apps-std-support-writable-sensor-registry.patch"
      ];
      doCheck = true;
    });

    # Reads illuminance from Microsoft's "color" sensor, because the standard
    # "ambient_light" one only ever reports 0 here. Kept out of the top-level
    # libssc: this mapping is wrong for every other Qualcomm device.
    libssc = final.libssc.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        "${sp11}/userspace/libssc/0001-light-use-surface-color-sensor.patch"
      ];
    });
    iioSensorProxy = final.iio-sensor-proxy.override { inherit (final.sp11) libssc; };

    # ── Power profiles ──────────────────────────────────────────────
    #
    # The Surface EC's profiles show up under /sys/class/platform-profile, but
    # power-profiles-daemon only looks at the ACPI path, which device tree
    # machines don't have. The tests mock that path, so they can't pass.
    powerProfilesDaemon = final.power-profiles-daemon.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        "${sp11}/userspace/power-profiles-daemon/0001-sp11-use-platform-profile-class.patch"
      ];
      mesonFlags = builtins.filter (f: !final.lib.hasPrefix "-Dtests=" f) old.mesonFlags ++ [
        "-Dtests=false"
      ];
      doCheck = false;
    });

    # The EC profile alone doesn't limit the CPU, so this follows the active
    # profile and caps the clocks (turbineBMW's rootfs script).
    powerProfileCpufreq =
      final.runCommand "sp11-power-profile-cpufreq"
        {
          nativeBuildInputs = [ final.makeWrapper ];
          python = final.python3.withPackages (ps: [
            ps.dbus-python
            ps.pygobject3
          ]);
        }
        ''
          mkdir -p $out/libexec
          substitute ${sp11}/rootfs/usr/local/libexec/sp11-power-profile-cpufreq \
            $out/libexec/sp11-power-profile-cpufreq \
            --replace-fail '#!/usr/bin/python3' "#!$python/bin/python3"
          chmod +x $out/libexec/sp11-power-profile-cpufreq
          wrapProgram $out/libexec/sp11-power-profile-cpufreq \
            --prefix GI_TYPELIB_PATH : ${final.lib.getLib final.glib}/lib/girepository-1.0
        '';

    # ── Face unlock ─────────────────────────────────────────────────
    #
    # facelock (tyvsmith) + turbineBMW's three out-of-tree patches, written
    # against the revision below (his facelock package). No `tpm` feature:
    # the Surface has no TPM under Linux and the keyfile backend is what the
    # SP11 module uses. The daemon dlopens libonnxruntime at runtime
    # (ort load-dynamic), so ONNXRUNTIME env is wired in the NixOS module.
    facelock = final.rustPlatform.buildRustPackage {
      pname = "facelock";
      version = "0.2.1-r153";

      src = final.fetchFromGitHub {
        owner = "tyvsmith";
        repo = "facelock";
        rev = "82307d0cb77e557d12a7b4a1987f3093b9f58a49";
        hash = "sha256-lQ6hnfpBSjqn9rKCnNs59Ke0wQu+T9MFvnTrGZUEXp8=";
      };

      patches = map (p: "${omarchyPackage "facelock"}/${p}") [
        "0001-camera-read-the-platform-identity-of-a-symlinked-device.patch"
        "0002-daemon-keep-the-camera-off-from-PrepareForSleep-until-resume.patch"
        "0003-daemon-interrogate-a-late-camera-before-the-next-authentication.patch"
      ];

      cargoHash = "sha256-vktIUnXns/tnNniI5FwhuQygInEsD3VridmJGwQ183s=";

      # Upstream runs the workspace test suite in CI; it needs a camera and is
      # slow, skip on the tablet build.
      doCheck = false;

      # nixpkgs' cargo hook forces AWS_LC_SYS_USE_SYSTEM=1, and this nixpkgs
      # buildRustPackage doesn't auto-apply defaultCrateOverrides, so we wire
      # the system aws-lc in by hand (the monocle pattern): pkg-config finds
      # aws-lc.pc from the dev output.
      nativeBuildInputs = [
        final.makeWrapper
        final.gettext # msgfmt for the locale catalogs
        final.pkg-config
        final.libclang # bindgen's libclang.so lives in the lib output
        final.patchelf # see installPhase: NEEDED preload for the ORT loader
      ];

      # bindgen 0.65 doesn't discover libclang in the store on its own; point
      # it at the lib output explicitly. And it ignores NIX_CFLAGS_COMPILE, so
      # hand the kernel uapi headers (linux/videodev2.h) to clang directly.
      LIBCLANG_PATH = "${final.lib.getLib final.libclang}/lib";
      BINDGEN_EXTRA_CLANG_ARGS = "-isystem ${final.linuxHeaders}/include -isystem ${final.glibc.dev}/include";

      buildInputs = [
        final.libxkbcommon # workspace dep (lock-screen key grabbing)
        final.aws-lc # aws-lc-sys links this (rustls default crypto backend)
        final.linuxHeaders # bindgen: linux/videodev2.h for v4l2-sys-mit
        final.sqlite # rusqlite (system sqlite, not bundled) in facelock-store
      ];

      meta.mainProgram = "facelock";

      # rustPlatform already built the workspace; install like the Arch package.
      # cargoBuildHook builds with --target, so artifacts live under
      # target/<triple>/release, not target/release.
      installPhase = ''
        runHook preInstall

        release=
        for d in target/*/release target/release; do
          test -f "$d/facelock" && release=$d && break
        done
        test -n "$release" || {
          echo "no facelock binary under target/; dumping state:" >&2
          ls -la target/ >&2 || true
          find target -maxdepth 3 -name facelock >&2 || true
          env | grep -iE 'cargo|target' >&2 || true
          exit 1
        }

        install -Dm755 $release/facelock $out/bin/facelock
        install -Dm755 $release/facelock-polkit-agent $out/bin/facelock-polkit-agent
        install -Dm755 $release/libpam_facelock.so $out/lib/security/pam_facelock.so

        # config template + quirks database (modules write /etc declaratively;
        # these are the factory copies).
        # The facelock ONNX loader dlopens its gated trusted copy via
        # /proc/self/fd/N, which makes $ORIGIN useless (it expands to
        # /proc/self/fd); a uid-0 process rejects ORT_DYLIB_PATH; and NixOS'
        # glibc has no ld.so.cache. But ld.so reuses ALREADY-LOADED objects to
        # satisfy a new dlopen's NEEDED entries — so preload libstdc++ and
        # libprotobuf-lite (the only two NEEDED of the ONNX runtime that the
        # compiled-in glibc/xgcc fallback dirs can't resolve) at exec time.
        # RUNPATH entries are compiled in, so AT_SECURE cannot block them.
        patchelf --add-rpath ${final.protobuf.lib}/lib $out/bin/facelock
        patchelf --add-needed libstdc++.so.6 --add-needed libprotobuf-lite.so.37.0.0 $out/bin/facelock

        install -Dm644 config/facelock.toml $out/share/facelock/config.toml
        install -Dm644 -t $out/share/facelock/quirks.d config/quirks.d/*.toml

        bash scripts/install-locale-catalogs.sh $out/share/locale

        install -Dm644 systemd/facelock-daemon.service $out/lib/systemd/system/facelock-daemon.service

        # D-Bus policy + activation file. The activation Exec= must point at
        # the store (there is no /usr/bin on NixOS).
        install -Dm644 dbus/org.facelock.Daemon.conf $out/share/dbus-1/system.d/org.facelock.Daemon.conf
        install -Dm644 dbus/org.facelock.Daemon.service $out/share/dbus-1/system-services/org.facelock.Daemon.service
        substituteInPlace $out/share/dbus-1/system-services/org.facelock.Daemon.service \
          --replace-fail /usr/bin/facelock $out/bin/facelock

        install -Dm644 dist/facelock.tmpfiles $out/lib/tmpfiles.d/facelock.conf

        install -Dm644 LICENSE-MIT $out/share/licenses/$pname/LICENSE-MIT
        install -Dm644 LICENSE-APACHE $out/share/licenses/$pname/LICENSE-APACHE

        runHook postInstall
      '';
    };

    # The two non-optional models of `facelock setup --models standard`
    # (models/manifest.toml in the facelock repo; sha256s from the same file,
    # re-verified by the daemon at every startup).
    facelockModels = final.stdenvNoCC.mkDerivation {
      pname = "facelock-models";
      version = "assets";
      srcs = [
        (final.fetchurl {
          url = "https://github.com/tyvsmith/facelock/releases/download/assets/scrfd_2.5g_bnkps.onnx";
          hash = "sha256-vCS7NJSRSBw8p5PPiTBnIxYsKAyyhMWl5J3zdgv1ws4=";
        })
        (final.fetchurl {
          url = "https://github.com/tyvsmith/facelock/releases/download/assets/w600k_r50.onnx";
          hash = "sha256-TAY0HDPCyh+GeB2rDoKfiK1bZL6fulbla8nr3vxhnkM=";
        })
      ];
      dontUnpack = true;
      installPhase = ''
        mkdir -p $out/models
        cp ${
          final.fetchurl {
            url = "https://github.com/tyvsmith/facelock/releases/download/assets/scrfd_2.5g_bnkps.onnx";
            hash = "sha256-vCS7NJSRSBw8p5PPiTBnIxYsKAyyhMWl5J3zdgv1ws4=";
          }
        } $out/models/scrfd_2.5g_bnkps.onnx
        cp ${
          final.fetchurl {
            url = "https://github.com/tyvsmith/facelock/releases/download/assets/w600k_r50.onnx";
            hash = "sha256-TAY0HDPCyh+GeB2rDoKfiK1bZL6fulbla8nr3vxhnkM=";
          }
        } $out/models/w600k_r50.onnx
      '';
    };

    # facelock only loads ONNX Runtime from fixed /usr/lib*/… roots behind a
    # hard gate (facelock-face/src/provider.rs): real root-owned file,
    # nlink==1, no group/world-write, RUNPATH empty or $ORIGIN only. That
    # excludes nixpkgs store paths on three counts (auto-optimise-store makes
    # every store file >=4 KiB nlink>=2; the store RUNPATH is foreign;
    # versioned-SONAME symlink delivery). So deliver a plain tmpfs copy — see
    # the face module's stage service + bind mount — with the RUNPATH
    # rewritten to $ORIGIN. The NEEDED deps (libstdc++, libprotobuf-lite,
    # glibc, libgcc_s) are NOT resolved from here: they are preloaded at exec
    # via the facelock binary's own NEEDED (patchelf step in the facelock
    # package above), and ld.so reuses loaded objects for the dlopen.
    onnxruntimeTrusted =
      final.runCommand "onnxruntime-facelock"
        {
          nativeBuildInputs = [ final.patchelf ];
        }
        ''
          mkdir -p $out
          cp -L ${final.onnxruntime}/lib/libonnxruntime.so.1 $out/libonnxruntime.so.1
          cp -L ${final.onnxruntime}/lib/libonnxruntime_providers_shared.so $out/
          # cp -L keeps the source's read-only mode; patchelf needs write.
          chmod u+w $out/*
          patchelf --set-rpath '$ORIGIN' $out/libonnxruntime.so.1
          chmod 0555 $out/*
        '';

    # IR camera glue: stable node symlink rule, CAMSS graph wiring (needs
    # media-ctl + v4l2-ctl), and the facelock platform quirk. The udev rule's
    # SYSTEMD_WANTS and the PAM lane both drive the same wrapped script.
    faceData =
      let
        irGraph = final.runCommand "surface-pro-11-ir-graph" { } ''
          mkdir -p $out/bin
          substitute ${face}/surface-pro-11-ir-graph $out/bin/surface-pro-11-ir-graph \
            --replace-fail '#!/bin/sh' '#!${final.bash}/bin/sh'
          chmod +x $out/bin/surface-pro-11-ir-graph
        '';
      in
      final.symlinkJoin {
        name = "surface-pro-11-face-data";
        paths = [ irGraph ];
        nativeBuildInputs = [ final.makeWrapper ];
        postBuild = ''
          # v4l-utils goes on the script's PATH only, NOT into paths=: joining
          # its output would also merge its lib/udev/rules.d (70-infrared.rules
          # calls /usr/bin/ir-keytable, which fails the NixOS udev check).
          # The rest is what the script calls: a systemd unit's PATH has no awk,
          # and without it the script can't see that the links are gone.
          wrapProgram $out/bin/surface-pro-11-ir-graph --prefix PATH : ${
            final.lib.makeBinPath [
              final.v4l-utils
              final.coreutils
              final.gawk
              final.gnugrep
              final.gnused
            ]
          }
          mkdir -p $out/lib/udev/rules.d $out/share/facelock/quirks.d
          cp ${face}/70-surface-pro-11-ir.rules $out/lib/udev/rules.d/
          cp ${face}/60-surface-pro-11-ir.toml $out/share/facelock/quirks.d/
        '';
      };
  };
}
