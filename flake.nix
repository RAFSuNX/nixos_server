{
  description = "nixos cluster";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs = { self, nixpkgs }: {

    nixosConfigurations =
      let
        cfg = import /etc/local/config.nix;

        mkHost =
          hostname:
          nixpkgs.lib.nixosSystem {
            system = "aarch64-linux";
            specialArgs = {
              inherit (cfg) nodeIPs adminUser;
              workerNodes = cfg.workerNodes or [ ];
              initNode = cfg.initNode or (builtins.head (builtins.attrNames cfg.nodeIPs));
              sshCaPublicKey = cfg.sshCaPublicKey;
            };
            modules = [
              ./hosts/${hostname}
              /etc/local/hardware-configuration.nix
              ./modules/common.nix
              ./modules/k3s.nix
              ./modules/glusterfs.nix
              ./modules/longhorn.nix
              ./modules/security.nix
              ./modules/doppler.nix
              ./modules/netbird.nix
              { users.users.${cfg.adminUser}.openssh.authorizedKeys.keys = cfg.sshKeys.${hostname}; }
            ];
          };
      in
      nixpkgs.lib.genAttrs (builtins.attrNames cfg.nodeIPs) mkHost;

    formatter = nixpkgs.lib.genAttrs [ "aarch64-linux" "x86_64-linux" ] (
      system: nixpkgs.legacyPackages.${system}.nixfmt-tree
    );

  };
}
