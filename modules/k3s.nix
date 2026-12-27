{
  config,
  lib,
  pkgs,
  nodeIPs,
  workerNodes,
  initNode,
  ...
}:

let
  hostname = config.networking.hostName;
  isInitNode = hostname == initNode;
  isWorker = builtins.elem hostname workerNodes;

  tlsSans = map (n: "--tls-san=${n}") (builtins.attrNames nodeIPs);

  flannelConf = pkgs.writeText "flannel-conf.json" (
    builtins.toJSON {
      Network = "10.42.0.0/16";
      EnableIPv4 = true;
      EnableIPv6 = false;
      IPv6Network = "::/0";
      Backend = {
        Type = "vxlan";
        MTU = 7950;
      };
    }
  );

  serverFlags = [
    "--disable=traefik"
    "--disable=local-storage"
    "--disable=servicelb"
    "--disable-cloud-controller"
    "--flannel-iface=tailscale0"
    "--flannel-conf=${flannelConf}"
    "--node-ip=${nodeIPs.${hostname}}"
    "--advertise-address=${nodeIPs.${hostname}}"
    "--node-external-ip=${nodeIPs.${hostname}}"
    "--write-kubeconfig-mode=0644"
    "--node-taint=node-role.kubernetes.io/control-plane=:PreferNoSchedule"
  ]
  ++ tlsSans;

  agentFlags = [
    "--flannel-iface=tailscale0"
    "--node-ip=${nodeIPs.${hostname}}"
    "--node-external-ip=${nodeIPs.${hostname}}"
  ];
in
{
  services.k3s = {
    enable = true;
    package = pkgs.k3s_1_36;
    role = if isWorker then "agent" else "server";
    tokenFile = "/run/secrets/k3s_token";

    serverAddr = lib.mkIf (!isInitNode) "https://${initNode}:6443";

    extraFlags =
      if isWorker then
        agentFlags
      else if isInitNode then
        [ "--cluster-init" ] ++ serverFlags
      else
        serverFlags;
  };

  systemd.services.k3s = {
    after = [
      "tailscaled.service"
      "doppler-secrets.service"
    ];
    wants = [ "tailscaled.service" ];
    requires = [ "doppler-secrets.service" ];
  };

  environment.variables.KUBECONFIG = "/etc/rancher/k3s/k3s.yaml";

  environment.systemPackages = with pkgs; [
    kubectl
    k9s
  ];
}
