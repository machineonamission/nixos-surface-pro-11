{
  description = "NixOS support for the Microsoft Surface Pro 11 (Snapdragon X Elite X1E80100, codename Denali)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # turbineBMW's kernel port + userspace fixes for the SP11.
    # flake=false: it ships no flake; we consume the tree as a raw source.
    sp11-linux = {
      url = "github:turbineBMW/surface-pro-11-linux";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      sp11-linux,
    }:
    let
      pkgs = nixpkgs.legacyPackages.aarch64-linux.extend self.overlays.default;
    in
    {
      overlays.default = import ./overlay.nix { inherit sp11-linux; };

      nixosModules.default = {
        imports = [
          ./modules/hardware.nix
          ./modules/audio.nix
          ./modules/camera.nix
          ./modules/face.nix
          ./modules/power.nix
          ./modules/sensors.nix
          ./modules/hdr.nix
        ];
      };
      nixosModules.hardware = {
        imports = [ ./modules/hardware.nix ];
      };
      nixosModules.audio = {
        imports = [ ./modules/audio.nix ];
      };
      nixosModules.camera = {
        imports = [ ./modules/camera.nix ];
      };
      nixosModules.face = {
        imports = [ ./modules/face.nix ];
      };
      nixosModules.power = {
        imports = [ ./modules/power.nix ];
      };
      nixosModules.sensors = {
        imports = [ ./modules/sensors.nix ];
      };
      nixosModules.hdr = {
        imports = [ ./modules/hdr.nix ];
      };

      # The slow or patched builds, e.g. to push them to your own binary cache.
      packages.aarch64-linux = {
        inherit (pkgs.sp11.kernel) kernel;
        inherit (pkgs.sp11)
          facelock
          hexagonrpc
          iioSensorProxy
          powerProfilesDaemon
          libcamera
          pipewire
          wireplumber
          ;
      };

      # `nix flake check --no-build` evaluates a minimal system with every
      # module on. firmware stays null, so it also covers that path.
      nixosConfigurations.example = nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        modules = [
          self.nixosModules.default
          {
            nixpkgs.overlays = [ self.overlays.default ];
            nixpkgs.config.allowUnfree = true; # linux-firmware
            hardware.surfacePro11.enable = true;
            hardware.surfacePro11.faceUnlock.enable = true;
            hardware.surfacePro11.sensors.config = "/dev/null"; # evaluated only
            hardware.surfacePro11.hdr.enable = true;
            fileSystems."/" = {
              device = "/dev/disk/by-label/nixos";
              fsType = "xfs";
            };
            fileSystems."/boot" = {
              device = "/dev/disk/by-label/ESP";
              fsType = "vfat";
            };
            system.stateVersion = "26.11";
          }
        ];
      };
    };
}
