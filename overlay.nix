# Everything derivable from the turbineBMW surface-pro-11-linux source tree
# (kernel port, AudioReach topology, WiFi board firmware, Bluetooth address
# helper, UCM2 overlay). Consumed by modules/hardware.nix + modules/audio.nix
# — never import this overlay by hand.
#
# sp11-linux is the flake input (flake=false → plain source tree).
{ sp11-linux }:
final: prev:
let
  sp11 = sp11-linux;

  # turbineBMW's build identity: the tree self-reports 7.2.0 (7.3 merge-window
  # snapshot, no v7.3 tag existed yet) and the release name comes from
  # KERNELRELEASE= in their build script. nixpkgs manualConfig derives
  # kernel.release from Makefile + CONFIG_LOCALVERSION and fails the build
  # unless it matches modDirVersion — so rewrite that one config line.
  kernelVersion = "7.2.0-sp11-73beta1";

  kernelConfig = final.runCommand "sp11-kernel-config" { } ''
    substitute ${sp11}/kernel/port-7.3/config $out \
      --replace 'CONFIG_LOCALVERSION=""' 'CONFIG_LOCALVERSION="-sp11-73beta1"' \
      --replace '# CONFIG_VIDEO_QCOM_IRIS is not set' 'CONFIG_VIDEO_QCOM_IRIS=m'
  '';

  # RootFS UCM confs (user-validated against the X1E80100 AudioReach topology
  # this repo's kernel ships; the upstream alsa-ucm-conf dispatcher has no
  # SP11 match, which is why the card enumerates with no profile).
  #
  # Surface11-HiFi.conf is vendored from turbineBMW/omarchy-pkgs 5e17a6c: same
  # routing as the rootfs one, but 84/12 instead of 81/6 for the speaker gains.
  # It needs the patched snd-soc-x1e80100 from modules/audio.nix: the stock
  # driver rejects those values, and then the speakers don't come up at all.
  ucmData = final.runCommand "sp11-ucm-data" { } ''
    mkdir -p $out/share/alsa/ucm2/Qualcomm/x1e80100
    cp ${sp11}/rootfs/usr/share/alsa/ucm2/Qualcomm/x1e80100/MICROSOFT-Surface-Pro-11.conf $out/share/alsa/ucm2/Qualcomm/x1e80100/
    cp ${./modules/files/Surface11-HiFi.conf} $out/share/alsa/ucm2/Qualcomm/x1e80100/Surface11-HiFi.conf
  '';
in
{
  sp11 = {
    source = sp11;

    kernel = final.linuxKernel.packagesFor (
      final.linuxKernel.manualConfig {
        pname = "linux-sp11";
        version = kernelVersion;

        # Base: mainline snapshot 548e7bcd0c54 (BUILDINFO in kernel/port-7.3/).
        # The flat end-state patch applies cleanly to this exact snapshot.
        src = final.fetchzip {
          url = "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/snapshot/548e7bcd0c5460ddcbca9600cea603ebeebf4da7.tar.gz";
          hash = "sha256-eptSoicdrAECqyj4dqs0qbNeZML4jn1ziQeJyOWEUEo=";
          name = "linux-sp11-base";
        };

        configfile = kernelConfig;

        # configfile is a derivation: allowImportFromDerivation makes nixpkgs
        # readFile it (IFD) so CONFIG_MODULES=y is seen → modules output →
        # non-empty depmod closure for the initrd.
        allowImportFromDerivation = true;

        kernelPatches = [
          {
            name = "sp11-port-7.3";
            patch = "${sp11}/kernel/port-7.3/sp11-port-7.3.patch";
          }
          final.kernelPatches.bridge_stp_helper
          final.kernelPatches.request_key_helper
        ];

        # manualConfig ships features = { } otherwise; systemd-boot + the
        # initrd read efiBootStub (arm64 Image is a PE with the stub,
        # CONFIG_EFI_STUB=y in their config).
        features = {
          efiBootStub = true;
          zfsSupport = false;
        };

        extraMeta.branch = "7.2";
      }
    );

    # One in-tree module rebuilt with extra patches, for
    # boot.extraModulePackages: it lands in updates/, which depmod prefers
    # over the kernel's own copy. Saves rebuilding the whole kernel for a
    # change to one driver.
    patchedModule =
      {
        kernel, # config.boot.kernelPackages.kernel
        name,
        dir, # e.g. "drivers/power/supply"
        modules, # the .ko files to install from dir
        patches,
      }:
      final.stdenv.mkDerivation {
        pname = "sp11-${name}";
        inherit (kernel) version src;
        patches = (kernel.patches or [ ]) ++ patches;
        postPatch = "patchShebangs scripts";

        nativeBuildInputs =
          kernel.moduleBuildDependencies
          ++ (with final; [
            bc
            bison
            flex
            kmod
            openssl
            python3
          ]);
        hardeningDisable = [
          "pic"
          "format"
        ];
        enableParallelBuilding = true;

        # Same config and symbol table as the running kernel, so the version
        # magic matches.
        configurePhase = ''
          runHook preConfigure
          build=${kernel.dev}/lib/modules/${kernel.modDirVersion}/build
          cp ${kernel.configfile} .config
          chmod u+w .config
          cp $build/Module.symvers .
          make $makeFlags -j$NIX_BUILD_CORES modules_prepare
          runHook postConfigure
        '';
        makeFlags = kernel.commonMakeFlags or [ ];
        buildPhase = ''
          runHook preBuild
          make $makeFlags -j$NIX_BUILD_CORES M=${dir} modules
          runHook postBuild
        '';
        installPhase = ''
          runHook preInstall
          for ko in ${toString modules}; do
            install -Dm444 ${dir}/$ko -t $out/lib/modules/${kernel.modDirVersion}/updates
            test "$(modinfo -F vermagic ${dir}/$ko | cut -d' ' -f1)" = "${kernel.modDirVersion}"
          done
          runHook postInstall
        '';

        meta.platforms = [ "aarch64-linux" ];
      };

    # AudioReach topology: without it the sound card never registers; the
    # kernel loads it by the sound node's model name. Merged upstream but
    # missed the linux-firmware v1.0.4 cut.
    audioTopology = final.stdenv.mkDerivation {
      pname = "sp11-audioreach-topology";
      version = "20260918";
      src = final.fetchFromGitHub {
        owner = "linux-msm";
        repo = "audioreach-topology";
        rev = "993a17dcb672357998a463a73f120064d6c74f4f";
        hash = "sha256-L2qem2uUvV/AgQRZCl/LOmAdaWyc13pDTlNjEXDtgVc=";
      };
      nativeBuildInputs = [
        final.cmake
        final.alsa-utils # alsatplg
        final.m4
      ];
      configurePhase = "true";
      buildPhase = ''
        runHook preBuild
        cmake -B build -S .
        cmake --build build --target topology_X1E80100-Microsoft-Surface-Pro-11
        runHook postBuild
      '';
      installPhase = ''
        runHook preInstall
        install -Dm644 build/qcom/x1e80100/X1E80100-Microsoft-Surface-Pro-11-tplg.bin \
          $out/lib/firmware/qcom/x1e80100/X1E80100-Microsoft-Surface-Pro-11-tplg.bin
        runHook postInstall
      '';
    };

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

    # Full ucm2 tree + SP11 support. ALSA_CONFIG_UCM2 replaces the whole ucm2
    # search dir (parser.c), so this must be complete: alsa-ucm-conf as base,
    # the SP11 confs under Qualcomm/x1e80100/, and a DMI match appended to the
    # x1e80100 conf.d dispatcher (the CardLongName probe would pin one exact
    # SMBIOS SKU string; the dispatcher's DMI regex covers every SP11 — and
    # SP11 5G — board regardless of SKU).
    ucm = final.runCommand "alsa-ucm2-sp11" { } ''
      mkdir -p $out/share/alsa/ucm2
      cp -aL ${final.alsa-ucm-conf}/share/alsa/ucm2/. $out/share/alsa/ucm2/
      chmod -R u+w $out/share/alsa/ucm2
      cp -a ${ucmData}/share/alsa/ucm2/. $out/share/alsa/ucm2/
      cat >> $out/share/alsa/ucm2/conf.d/x1e80100/x1e80100.conf <<'EOF'

      # Surface Pro 11 family ("Denali" + variants), sp11-linux UCM confs.
      If.SURFACEPro11 {
      	Condition {
      		Type RegexMatch
      		String "''${var:DMI_info}"
      		Regex "Microsoft Corporation.*Surface.*Microsoft Surface Pro, 11th Edition"
      	}
      	True.Include.pro11.File "/Qualcomm/x1e80100/MICROSOFT-Surface-Pro-11.conf"
      }
      EOF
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
    # facelock (tyvsmith) + the three turbineBMW out-of-tree patches, vendored
    # under modules/facelock/ (shas match the Arch PKGBUILD). No `tpm` feature:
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

      patches = [
        ./modules/facelock/0001-camera-read-the-platform-identity-of-a-symlinked-device.patch
        ./modules/facelock/0002-daemon-keep-the-camera-off-from-PrepareForSleep-until-resume.patch
        ./modules/facelock/0003-daemon-interrogate-a-late-camera-before-the-next-authentication.patch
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
          substitute ${./modules/facelock/surface-pro-11-ir-graph} $out/bin/surface-pro-11-ir-graph \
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
          cp ${./modules/facelock/70-surface-pro-11-ir.rules} $out/lib/udev/rules.d/70-surface-pro-11-ir.rules
          cp ${./modules/facelock/60-surface-pro-11-ir.toml} $out/share/facelock/quirks.d/60-surface-pro-11-ir.toml
        '';
      };
  };
}
