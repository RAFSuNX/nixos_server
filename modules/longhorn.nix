{ config, pkgs, ... }:

{
  services.openiscsi = {
    enable = true;
    name = "iqn.2016-09.com.longhorn:${config.networking.hostName}";
  };

  boot.kernelModules = [
    "iscsi_tcp"
    "dm_crypt"
  ];

  environment.systemPackages = with pkgs; [
    nfs-utils
    util-linux
    e2fsprogs
    cryptsetup
  ];

  systemd.tmpfiles.rules = [
    "L+ /usr/bin/iscsiadm - - - - ${pkgs.openiscsi}/bin/iscsiadm"
    "L+ /usr/local/bin    - - - - /run/current-system/sw/bin"
  ];
}
