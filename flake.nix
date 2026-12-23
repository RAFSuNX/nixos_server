# =============================================================================
# NixOS Cluster Flake
# =============================================================================
# aarch64 cluster. Node list is derived from /etc/local/config.nix's nodeIPs
# (one nixosConfiguration per key) — add or remove a node there, not here.
#
# Secrets: managed by Doppler, written to /run/secrets/ at boot.
# =============================================================================

{
  description = "nixos cluster";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs = { self, nixpkgs }: {

    nixosConfigurations =
      let
        # Local-only config, lives outside the repo — copy from config.nix.example
        cfg = import /etc/local/config.nix;

        mkHost =
          hostname:
          nixpkgs.lib.nixosSystem {
            system = "aarch64-linux";
            specialArgs = {
              inherit (cfg) nodeIPs adminUser;
              workerNodes = cfg.workerNodes or [ ];
              initNode = cfg.initNode or (builtins.head (builtins.attrNames cfg.nodeIPs));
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
              # SSH keys from config.nix — not in git
              { users.users.${cfg.adminUser}.openssh.authorizedKeys.keys = cfg.sshKeys.${hostname}; }
            ];
          };
      in
      nixpkgs.lib.genAttrs (builtins.attrNames cfg.nodeIPs) mkHost;

    # `nix fmt` — nixfmt-tree wraps nixfmt (the official NixOS formatter) for whole-tree formatting.
    formatter = nixpkgs.lib.genAttrs [ "aarch64-linux" "x86_64-linux" ] (
      system: nixpkgs.legacyPackages.${system}.nixfmt-tree
    );

  };
}
