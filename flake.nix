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
      systems = [
        "aarch64-linux"
        "x86_64-linux"
      ];
      forAllSystems =
        f:
        nixpkgs.lib.genAttrs systems (
          system: f (nixpkgs.legacyPackages.${system}.extend self.overlays.default)
        );
    in
    {
      overlays.default = import ./overlay.nix { inherit sp11-linux; };

      nixosModules.default = {
        imports = [
          ./modules/hardware.nix
          ./modules/audio.nix
          ./modules/camera.nix
          ./modules/face.nix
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

      # Standalone smoke test: a minimal SP11 system (no root FS, build only).
      # firmware stays null → the module only warns.
      packages = forAllSystems (pkgs: {
        kernel = pkgs.sp11.kernel;
        facelock = pkgs.sp11.facelock;
      });
    };
}
