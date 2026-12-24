{
  description = "Homelab flakes configuration";

  inputs.nixpkgs.url = "nixpkgs";

  # Keep the AI runner current without upgrading the Nixpkgs used by other hosts.
  # Pinned to the Nixpkgs PR commit that packages GitHub Actions Runner 2.339.1.
  inputs.nixpkgs-runner.url =
    "github:flyingcircusio/nixpkgs/630f85a416ac9d0ae70c934318298a27307e482f";

  outputs =
    { self, nixpkgs, nixpkgs-runner }:
    let
      system = "x86_64-linux";
      runnerPkgs = nixpkgs-runner.legacyPackages.${system};
    in
    {
      nixosConfigurations.ai = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = {
          inherit runnerPkgs;
        };
        modules = [ ./modules/base/qemu.nix ./hosts/ai/configuration.nix ];
      };

      nixosConfigurations.apps = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./modules/base/qemu.nix ./hosts/apps/configuration.nix ];
      };

      nixosConfigurations.infra = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./modules/base/qemu.nix ./hosts/infra/configuration.nix ];
      };

      nixosConfigurations.obs = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./modules/base/qemu.nix ./hosts/obs/configuration.nix ];
      };

      nixosConfigurations.dev = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./modules/base/qemu.nix ./hosts/dev/configuration.nix ];
      };
      nixosConfigurations.template = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./modules/base/qemu.nix ./hosts/template/configuration.nix ];
      };
    };
}
