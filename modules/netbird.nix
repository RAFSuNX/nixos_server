{ ... }:

# Netbird runs alongside Tailscale, not in place of it — k3s/flannel still
# binds to tailscale0 (see k3s.nix). This just gives a second, independent
# mesh path to each node for testing/redundancy.
#
# Requires a Doppler secret NETBIRD_SETUP_KEY (see doppler.nix), fetched to
# /run/secrets/netbird_setup_key before this service starts.

{
  # Lets these nodes act as exit nodes (enables IP forwarding for the routing
  # peer role). Who can actually use them is restricted on the Netbird account
  # side (route scoped to the personal-devices group), not here.
  services.netbird.useRoutingFeatures = "server";

  services.netbird.clients.wt0 = {
    port = 51820;

    login = {
      enable       = true;
      setupKeyFile = "/run/secrets/netbird_setup_key";
    };

    openFirewall         = true;  # WireGuard port, for direct (non-relayed) connections
    openInternalFirewall = true;  # traffic on the netbird-wt0 interface itself

    # Kernel-mode WireGuard was observed to silently wedge Linux-to-Linux P2P
    # (relay/signal report "Connected" but the handshake never completes).
    # Forcing userspace mode fixed it in testing. NB_LAZY_CONN is belt-and-
    # suspenders — already off account-wide, but a client-side guarantee in
    # case that account setting ever gets flipped back.
    # No NB_MTU equivalent exists; MTU needs `netbird-wt0 up --mtu <n>` by hand
    # if jumbo frames are ever needed here.
    environment = {
      NB_WG_KERNEL_DISABLED       = "true";
      NB_FORCE_USERSPACE_FIREWALL = "true";
      NB_LAZY_CONN                = "off";
    };

    # Declarative MTU — writes /etc/netbird-wt0/config.d/50-nixos.json,
    # overlaid onto config.json on every start. Matches the max usable
    # client MTU (8192 is the hard cap; 8200 gets rejected).
    config.MTU = 8192;
  };

  systemd.services.netbird-wt0 = {
    after = [ "doppler-secrets.service" ];
    wants = [ "doppler-secrets.service" ];

    # Without these, the embedded netbird-ssh server can authenticate a
    # session (JWT identity checks out) but can't actually impersonate the
    # local user to spawn their shell — it silently runs `-nologin` instead
    # and the session closes in a few ms.
    serviceConfig.AmbientCapabilities = [ "CAP_SETUID" "CAP_SETGID" ];
  };
}
