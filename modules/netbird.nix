{ ... }:

{
  boot.kernelModules = [ "wireguard" ];

  services.netbird.useRoutingFeatures = "server";

  services.netbird.clients.wt0 = {
    port = 51820;

    login = {
      enable = true;
      setupKeyFile = "/run/secrets/netbird_setup_key";
    };

    openFirewall = false;
    openInternalFirewall = true;

    environment = {
      NB_LAZY_CONN = "off";
    };

    config = {
      MTU = 8192;
      ServerSSHAllowed = false;
      IFaceBlackList = [
        "wt0"
        "wt"
        "utun"
        "tun0"
        "zt"
        "ZeroTier"
        "wg"
        "ts"
        "Tailscale"
        "tailscale"
        "docker"
        "veth"
        "br-"
        "lo"
        "flannel"
        "cni"
        "kube"
      ];
    };
  };

  systemd.services.netbird-wt0 = {
    after = [ "doppler-secrets.service" ];
    wants = [ "doppler-secrets.service" ];
  };
}
