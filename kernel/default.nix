# Omarchy's aarch64 kernel (linux-omarchy), with the Surface Pro 11 work
# turbineBMW carries in it. Everything comes from the sp11-omarchy flake input:
# kernel version, tarball hash, patches, config and device trees.
#
# What is ours: `overrides` below and the two packages that turn his recipe
# into a NixOS kernel. To go back to a nixpkgs kernel once the Surface is
# supported upstream, set boot.kernelPackages (and drop the
# hardware.deviceTree.dtbSource line in modules/hardware.nix).
{ sp11-omarchy }:
final:
let
  inherit (final) lib;
  readPkgbuild = import ./pkgbuild.nix { inherit lib; };

  # Only what gets used goes into the build, so a commit that doesn't touch
  # the kernel doesn't rebuild it.
  patchDir =
    recipe: patches:
    let
      wanted = lib.genAttrs patches (_: true);
      dir = builtins.path {
        name = "${builtins.unsafeDiscardStringContext (baseNameOf recipe)}-patches";
        path = recipe;
        filter = path: _: wanted ? ${baseNameOf path};
      };
    in
    map (p: "${dir}/${p}") patches;

  recipe = "${sp11-omarchy}/pkgbuilds/linux-omarchy-aarch64";
  pkgbuild = readPkgbuild recipe;
  version = pkgbuild.variable "pkgver";
  # prepare() writes "-$pkgrel" and "-omarchy" into localversion files.
  localVersion = "-${pkgbuild.variable "pkgrel"}-omarchy";

  # Changes to his config. Keep this short: every line is one more thing that
  # can break with a new kernel.
  overrides = {
    LOCALVERSION = ''"${localVersion}"'';
    # As nixpkgs does: its kernel build signs every module by itself instead
    # of with a key generated during the build.
    MODULE_SIG_KEY = ''""'';
    # Saves a lot of build time and memory. Costs BTF, and with it sched-ext.
    DEBUG_INFO_NONE = "y";
    DEBUG_INFO_DWARF5 = null;
    # Only logs undefined behaviour here. GCC writes the full path of every
    # source file into its records (-fmacro-prefix-map doesn't cover them), so
    # the image would refer to the -dev output and Nix reports a cycle.
    UBSAN = null;
    # Desktop GPUs, a large part of the build. Omarchy's kernel also runs on
    # machines that can have one.
    DRM_AMDGPU = null;
    DRM_RADEON = null;
    DRM_XE = null;
  };

  config =
    let
      render =
        name: value: if value == null then "# CONFIG_${name} is not set" else "CONFIG_${name}=${value}";
      nameOf =
        line:
        let
          m = builtins.match "(# )?CONFIG_([A-Za-z0-9_]+)(=.*| is not set)" line;
        in
        if m == null then null else lib.elemAt m 1;
      kept = lib.filter (
        line:
        let
          name = nameOf line;
        in
        name == null || !(overrides ? ${name})
      ) (lib.splitString "\n" (builtins.readFile "${recipe}/config.aarch64"));
    in
    kept ++ lib.mapAttrsToList render overrides;
in
rec {
  # The patched source, shared by the kernel and the device trees.
  kernelSource =
    assert lib.assertMsg (!lib.hasInfix "rc" version)
      "sp11-omarchy: kernel ${version} is a stable-review candidate, which kernel/default.nix can't fetch. Update the input again once the release is out.";
    final.applyPatches {
      name = "linux-omarchy-${version}${lib.removeSuffix "-omarchy" localVersion}-source";
      src = final.fetchurl {
        url = "https://cdn.kernel.org/pub/linux/kernel/v${lib.versions.major version}.x/linux-${version}.tar.xz";
        sha256 = pkgbuild.firstSha256;
      };
      # nvidia-*.patch are for NVIDIA's own modules, which we don't build.
      patches = patchDir recipe (lib.filter (p: !lib.hasPrefix "nvidia-" p) pkgbuild.patches);
      # His prepare() refuses patches that only almost fit, and so do we.
      patchFlags = [
        "-p1"
        "--fuzz=0"
      ];
    };

  kernel = final.linuxKernel.packagesFor (
    final.linuxKernel.manualConfig {
      pname = "linux-omarchy";
      inherit version;
      modDirVersion = "${version}${localVersion}";
      src = kernelSource;

      configfile = final.writeText "linux-omarchy-config" (lib.concatStringsSep "\n" config + "\n");
      # What NixOS modules look at, e.g. whether the kernel has modules at all.
      config = lib.listToAttrs (
        lib.concatMap (
          line:
          let
            m = builtins.match "(CONFIG_[^=]+)=([ym])" line;
          in
          lib.optional (m != null) (lib.nameValuePair (lib.elemAt m 0) (lib.elemAt m 1))
        ) config
      );

      # NixOS' own, for every kernel.
      kernelPatches = [
        final.kernelPatches.bridge_stp_helper
        final.kernelPatches.request_key_helper
      ];

      # See deviceTrees.
      buildDTBs = false;

      features.efiBootStub = true;
      extraMeta = {
        branch = lib.versions.majorMinor version;
        platforms = [ "aarch64-linux" ];
      };
    }
  );

  # The Surface Pro 11's device trees, from linux-omarchy-dtbs. A recipe of its
  # own in Omarchy too, so a device tree fix doesn't need a kernel build.
  deviceTrees =
    let
      dtbRecipe = "${sp11-omarchy}/pkgbuilds/linux-omarchy-dtbs";
      patches = patchDir dtbRecipe (readPkgbuild dtbRecipe).patches;
    in
    final.runCommand "sp11-device-trees"
      {
        nativeBuildInputs = [
          final.dtc
          final.stdenv.cc
        ];
        # prepare() and build() of linux-omarchy-dtbs, for our models only.
        passAsFile = [ "patchList" ];
        patchList = lib.concatLines patches;
      }
      ''
        mkdir -p tree/arch/arm64/boot tree/include tree/scripts/dtc
        cp -rL ${kernelSource}/arch/arm64/boot/dts tree/arch/arm64/boot/
        cp -rL ${kernelSource}/include/dt-bindings tree/include/
        cp -a ${kernelSource}/scripts/dtc/include-prefixes tree/scripts/dtc/
        chmod -R u+w tree

        while read -r patch; do
          if patch -d tree -Rp1 --fuzz=0 --dry-run -sf < "$patch" > /dev/null 2>&1; then
            echo "already in the kernel: $patch"
          else
            patch -d tree -Np1 --fuzz=0 < "$patch"
          fi
        done < "$patchListPath"

        cd tree
        mkdir -p $out/qcom
        for dts in arch/arm64/boot/dts/qcom/x1*-microsoft-denali*.dts; do
          name=$(basename "$dts" .dts)
          ${final.stdenv.cc.targetPrefix}cc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
            -I scripts/dtc/include-prefixes -o "$name.pre.dts" "$dts"
          dtc -q -@ -O dtb -b 0 -i "$(dirname "$dts")" -i scripts/dtc/include-prefixes \
            -o "$out/qcom/$name.dtb" "$name.pre.dts"
        done
        ls -l $out/qcom
      '';
}
