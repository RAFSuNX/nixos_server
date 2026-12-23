# NixOS Server Cluster

A declarative five-node aarch64 cluster running k3s, managed entirely from this
repository. Every node runs the exact same module set; per-node differences
(hostname, role, hardware, secrets) are resolved at build time, not by
hand-editing copies of the same files.

Nodes apply changes themselves: `git pull && nixos-rebuild switch --impure`.
There is no CI/CD pipeline and no central control plane for deployment — each
machine pulls and rebuilds on its own.

---

## Architecture

```
Internet
    |
    | (SSH only — all other ports blocked on the public NIC)
    |
+--------+   +--------+   +--------+   +--------+   +--------+
| systema|   | systemb|   | systemc|   | systemd|   | systeme|
+---+----+   +---+----+   +---+----+   +---+----+   +---+----+
    |             |             |             |             |
    +-------------+-------------+-------------+-------------+
                  |
          Tailscale mesh (primary)
          All inter-node traffic travels here.
          Firewall fully trusts tailscale0.
                  |
    +-------------+-------------+-------------+-------------+
    |             |             |             |             |
+---+----+   +---+----+   +---+----+   +---+----+   +---+----+
| Flannel|   | Flannel|   | Flannel|   | Flannel|   | Flannel|
| VXLAN  |   | VXLAN  |   | VXLAN  |   | VXLAN  |   | VXLAN  |
| 10.42.x|   | 10.42.x|   | 10.42.x|   | 10.42.x|   | 10.42.x|
+--------+   +--------+   +--------+   +--------+   +--------+
```

Nodes communicate primarily over Tailscale; Flannel runs VXLAN over
`tailscale0` so pod traffic never crosses the public internet unencrypted.
**Netbird** (`modules/netbird.nix`) runs alongside Tailscale on every node as
a second, independent mesh path — k3s/Flannel still bind to `tailscale0`
exclusively, Netbird is redundancy/testing only, not in the data path today.

Public-facing services are exposed through Cloudflare Tunnels. `cloudflared`
connects outbound from each node to Cloudflare's edge, so no inbound ports
beyond SSH need to be opened on any node.

---

## Node Roles

| Node    | Role                          |
|---------|-------------------------------|
| systema | init node, control-plane, etcd|
| systemb | control-plane, etcd           |
| systemc | control-plane, etcd           |
| systemd | worker                        |
| systeme | worker                        |

Role, cluster membership, and bootstrap are all driven entirely by the local
`config.nix` (see [Local Machine Config](#local-machine-config) below), not
by anything hardcoded in `modules/k3s.nix` or `flake.nix`:

- One `nixosConfiguration` is generated per key in `nodeIPs` — add or remove
  a node by editing that list (and creating/removing its `hosts/<name>/`
  directory), nothing in `flake.nix` needs to change.
- Any hostname listed in `workerNodes` joins as a k3s agent; everything else
  joins as a control-plane `server`.
- `initNode` names the node that runs `--cluster-init` and bootstraps the
  cluster; everyone else joins against it.

Control-plane nodes get a `node-role.kubernetes.io/control-plane=:PreferNoSchedule`
taint automatically (so workloads prefer worker nodes). Workers do **not** get
an automatic `ROLES` label in `kubectl get nodes` — kubelet refuses
`--node-labels` in the `node-role.kubernetes.io/*` namespace at bootstrap (not
in its allowed prefix list), so a worker's display label has to be applied
once, by hand, after it joins:

```bash
kubectl label node <worker-hostname> node-role.kubernetes.io/worker=true
```

This is purely cosmetic (affects only the `ROLES` column) — scheduling,
taints, and everything functional work correctly without it.

---

## Boot Sequence

```
network-online.target
        |
        v
doppler-secrets.service      Fetches secrets from Doppler, writes to
        |                    /run/secrets/ (tmpfs, cleared on reboot).
        |
        +----------+----------+
        |          |          |
        v          v          v
tailscaled   netbird-wt0   k3s.service
        |
        v
glusterd.service
        |
        v
glusterfs-mount.service      Retry loop until glusterd connects to peers.
```

Doppler runs first because Tailscale, Netbird, and k3s all need credentials
from it before they can start. Nothing sensitive lives in this repository.

---

## Secrets (Doppler)

Doppler is the single source of truth for cluster-wide secrets. Each node
holds exactly one file on disk outside of version control —
`/etc/doppler-token` — placed manually during provisioning.

At boot, `doppler-secrets.service` fetches everything below and writes it to
`/run/secrets/` (tmpfs — gone on reboot, re-fetched every boot):

| Secret                  | Used by                          |
|-------------------------|-----------------------------------|
| K3S_TOKEN               | k3s cluster join                  |
| TAILSCALE_AUTH_KEY      | Tailscale node auth                |
| CLUSTER_SSH_PRIVATE_KEY | Inter-node SSH                      |
| CLUSTER_SSH_PUB_KEY     | Inter-node SSH auth                 |
| NETBIRD_SETUP_KEY       | Netbird node auth (`netbird.nix`)  |

---

## Local Machine Config

`config.nix` (cluster inventory — `adminUser`, `workerNodes`, `nodeIPs`,
`sshKeys`) and each node's `hardware-configuration.nix` live at **`/etc/local/`
on each node — outside this repository entirely**, not just gitignored
inside it.

This is deliberate, not an oversight. Nix flakes only evaluate files that are
tracked in the flake's own git index; a file merely sitting in a gitignored,
untracked path inside `/etc/nixos` is invisible to the build and breaks
`nixos-rebuild` outright. The only alternative that keeps these files out of
git permanently is for them to live in a different directory altogether,
read via an absolute path. That's why:

- `flake.nix` imports `/etc/local/config.nix` and
  `/etc/local/hardware-configuration.nix` directly (absolute paths, defined
  once in `mkHost`, not repeated per host).
- Reading a path outside the flake's tracked tree requires Nix's `--impure`
  evaluation flag — this is the standard, intended mechanism for exactly this
  situation (local/host-specific files that are never meant to be
  reproducible from git history), not a workaround.

**Consequence:** rebuild with `sudo nixos-rebuild switch --impure` — plain
`switch` with no flags will fail with "not tracked by Git" once these files
are in place.

`config.nix.example` is the template for `/etc/local/config.nix`. See
[Adding a Node](#adding-a-node) for first-time setup.

---

## Storage

**Longhorn** provides distributed block storage for Kubernetes persistent
volumes. Every node runs open-iscsi and the Longhorn CSI components. Volumes
are replicated across nodes over the pod network.

**GlusterFS** provides a shared POSIX filesystem mounted at `/mnt/storage` on
every node. The volume is replicated across all nodes. The mount is retried
in a loop after glusterd starts, because Tailscale connectivity may not be
established immediately.

---

## Security

**Firewall** — default REJECT policy. Only SSH is open on public interfaces.
`tailscale0` is fully trusted.

**fail2ban** — permanent ban after 2 failed SSH attempts. The Tailscale CGNAT
range is excluded to avoid banning legitimate inter-node traffic.

**SSH** — password authentication and root login disabled, ED25519 host keys
only. Forwarding (X11, TCP, agent) disabled. Max 3 auth tries per connection.

**Kernel hardening** — ICMP redirects, source routing, and IPv6 router
advertisement acceptance disabled; reverse path filtering and SYN cookies
enabled; kernel pointer/dmesg access restricted; ASLR at full randomization;
ptrace scope restricted.

**Blacklisted modules** — uncommon filesystems, USB storage, and unused
network protocols are prevented from loading.

**Nothing secret is ever tracked by git**, on any node, anywhere — see
[Secrets](#secrets-doppler) and [Local Machine Config](#local-machine-config)
above.

---

## Repository Structure

```
.
├── flake.nix              Entry point. Generates one nixosConfiguration per
│                          key in /etc/local/config.nix's nodeIPs; imports
│                          /etc/local/config.nix and
│                          /etc/local/hardware-configuration.nix by absolute
│                          path (not tracked by git, see above).
├── flake.lock             Pinned nixpkgs revision.
├── config.nix.example     Template for /etc/local/config.nix.
├── LICENSE                MIT.
├── .github/
│   └── workflows/
│       └── check.yml      CI: evaluates every nixosConfiguration on push/PR.
├── hosts/
│   └── <hostname>/
│       └── default.nix    Just the hostname. Nothing else — hardware config
│                          lives outside the repo (see above).
└── modules/
    ├── common.nix         Shared config: networking, SSH, fail2ban,
    │                      Tailscale, vnstat, NTP, sysctl tuning.
    ├── k3s.nix            k3s role assignment and cluster flags.
    ├── netbird.nix        Secondary WireGuard mesh (redundancy/testing).
    ├── security.nix       Firewall, kernel hardening, blacklisted modules.
    ├── longhorn.nix       open-iscsi and path setup for Longhorn.
    ├── glusterfs.nix      GlusterFS daemon and /mnt/storage mount.
    └── doppler.nix        Boot-time secret fetch from Doppler.
```

---

## Deploying a Change

1. Edit the repo, commit, push to `main` from your own machine (not from a
   node) — nodes never need write access to GitHub.
2. On each node: `cd /etc/nixos && sudo git pull && sudo nixos-rebuild switch --impure`.
3. There's no auto-deploy — each node is pulled and rebuilt by hand,
   deliberately, one at a time. Changes that affect `modules/k3s.nix` or
   anything k3s reads should be rolled out to one node first and verified
   (`kubectl get nodes`, `kubectl get pods -A`) before touching the rest.

---

## Adding a Node

1. Provision a server, install NixOS, place `/etc/doppler-token`.
2. `sudo mkdir -p /etc/local`
3. Save the generated `hardware-configuration.nix` to
   `/etc/local/hardware-configuration.nix` (back it up before cloning this
   repo over `/etc/nixos` — `nixos-generate-config` writes it there by
   default).
4. Clone this repo to `/etc/nixos`.
5. `sudo cp /etc/nixos/config.nix.example /etc/local/config.nix` and fill in
   real values — this file is **shared across all nodes** (keyed by
   hostname), so copy the existing one from another node rather than
   starting from the template if the cluster already has nodes.
6. Add the new hostname to `nodeIPs` (placeholder IP is fine until Tailscale
   assigns a real one) and to `workerNodes` if it should be a worker.
7. Add the new hostname's SSH public key under `sshKeys`.
8. Create `hosts/<hostname>/default.nix` (copy an existing one, just the
   hostname line needs to change).
9. `sudo nixos-rebuild switch --flake /etc/nixos#<hostname> --impure`.
10. Once Tailscale assigns a real IP (`tailscale ip`), update `nodeIPs` in
    `/etc/local/config.nix` on **every** node (it's per-node local config, not
    synced — copy the updated file to each node, or re-edit by hand) and
    rebuild again.
11. Peer the node into the GlusterFS volume if shared storage is needed.
12. If the new node is a worker, apply its display label once it's `Ready`:
    `kubectl label node <hostname> node-role.kubernetes.io/worker=true`.
