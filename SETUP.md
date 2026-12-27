# NixOS Node Setup — Step by Step

Run these on a fresh NixOS install via serial console.

## Prerequisites
- Fresh NixOS install (default template)
- Doppler token ready (Doppler dashboard → your project → your environment → Service Tokens)
- The hostname this node will use (`systema`, `systemb`, ... or a new one —
  see the main [README](README.md#adding-a-node) if adding beyond the existing five)

---

## Steps

### 1. Place Doppler token
```bash
echo "DOPPLER_TOKEN=dp.st.prd.xxxxxxxxxxxx" | sudo tee /etc/doppler-token
sudo chmod 600 /etc/doppler-token
```

### 2. Back up the generated hardware config
```bash
sudo cp /etc/nixos/hardware-configuration.nix /tmp/hardware-configuration.nix
```

### 3. Clone this repo over /etc/nixos
```bash
sudo rm -rf /etc/nixos
sudo git clone <your-repo-url> /etc/nixos
```

### 4. Place local machine config
`config.nix` and `hardware-configuration.nix` live outside the repo, at
`/etc/local/` — see [README: Local Machine Config](README.md#local-machine-config)
for why.

```bash
sudo mkdir -p /etc/local
sudo cp /tmp/hardware-configuration.nix /etc/local/hardware-configuration.nix
```

If this is the first node in the cluster:
```bash
sudo cp /etc/nixos/config.nix.example /etc/local/config.nix
sudo nano /etc/local/config.nix
```

If joining an existing cluster, `config.nix` is shared across all nodes —
copy the current one from any existing node instead of starting from the
template:
```bash
scp existing-node:/etc/local/config.nix /tmp/config.nix
sudo mv /tmp/config.nix /etc/local/config.nix
```
Then add this node's hostname to `nodeIPs` (placeholder IP is fine for now)
and to `workerNodes` if it's a worker.

Admin SSH access needs no per-node key. The node trusts `sshCaPublicKey` and
accepts any certificate carrying the principal `<hostname>`, so an existing
cert works the moment this file is in place. Sign one with:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/cluster/<hostname>/<hostname> -N ""
ssh-keygen -s ~/.ssh/cluster/ca/cluster_ca -I rafsunx@<hostname> \
           -n <hostname> -V +52w -O clear -O permit-pty \
           ~/.ssh/cluster/<hostname>/<hostname>.pub
```

### 5. Rebuild
```bash
sudo nixos-rebuild switch --flake /etc/nixos#<hostname> --impure
```

---

## After Rebuild

### 6. Update nodeIPs with the real Tailscale IP
Once Tailscale connects, get the assigned IP:
```bash
sudo tailscale ip
```

Update `nodeIPs.<hostname>` in `/etc/local/config.nix` with the real IP on
**this node**, then rebuild again:
```bash
sudo nixos-rebuild switch --flake /etc/nixos#<hostname> --impure
```

`config.nix` is per-node local config, not synced between nodes — if other
nodes need to know this one's IP (they do, for `networking.hosts` and the TLS
SANs), copy the updated file to each of them too.

### 7. Verify everything is up
```bash
sudo systemctl status doppler-secrets
sudo systemctl status tailscaled
sudo systemctl status k3s
sudo fail2ban-client status sshd
kubectl get nodes
```

### 8. If this node is a worker
Apply its display role label once it shows `Ready` (kubelet can't set this
one at bootstrap — see [README: Node Roles](README.md#node-roles)):
```bash
kubectl label node <hostname> node-role.kubernetes.io/worker=true
```
