# DigitalOcean Droplet Setup for Quip Network Nodes

## Overview

This guide sets up a DigitalOcean Droplet that:

1. Points your DNS at a static IP
2. Runs a Quip Network node via Docker Compose
3. Auto-updates the node image via a cron job

---

## 1. Create the Droplet

### Recommended Spec

- **Image:** Ubuntu 24.04 LTS
- **Plan:** size for the validator, miner and dashboard together. The developers.quip.network [validator guide](https://developers.quip.network/docs/nodes/run-a-validator-testnet) gives 4 CPU cores (x86_64), 8 GB of RAM and a 200 GB SSD as the baseline for a validator alone; add the miner on top. The CPU miner defaults to a 16 GiB memory ceiling (not a reservation); a 2 GB / 1 vCPU droplet is not a validated minimum for this archive-node stack. Reserve memory for the validator/dashboard and monitor growing archive storage.
- **Region:** Closest to your users
- **Authentication:** SSH key (do not use password auth)
- **Networking:** Enable the free DigitalOcean firewall

### Via the DigitalOcean CLI

```bash
doctl compute droplet create my-quip-node \
  --region nyc1 \
  --size <validated-droplet-size> \
  --image ubuntu-24-04-x64 \
  --ssh-keys <your-ssh-key-fingerprint> \
  --wait
```

Note the **IPv4 address** from the output — you'll need it for DNS.

---

## 2. DNS Setup

At your DNS provider, create an **A record** pointing to the Droplet's IP:

| Type | Name                 | Value          | TTL |
|------|----------------------|----------------|-----|
| A    | mynode.example.com   | `<DROPLET_IP>` | 300 |

DNS propagation typically takes a few minutes to a few hours.

---

## 3. Initial Server Setup

SSH into the Droplet and run through these one-time steps:

```bash
ssh root@<DROPLET_IP>
```

### 3.1 System Updates

```bash
apt update && apt upgrade -y
```

### 3.2 Create a Non-Root User

```bash
adduser deploy
usermod -aG sudo deploy

# Copy SSH keys to the new user
rsync --archive --chown=deploy:deploy ~/.ssh /home/deploy

# Complete the root-only firewall and Docker installation below first.
# Then reconnect as deploy before cloning and operating the stack.
```

### 3.3 Configure the Firewall

```bash
ufw allow OpenSSH
ufw allow 20049/tcp    # Caddy dashboard, miner telemetry and substrate RPC
ufw allow 30333/tcp    # Validator libp2p TCP
ufw allow 30333/udp    # Published by compose; peering itself uses 30333/tcp
ufw allow 80/tcp       # Caddy HTTP + Let's Encrypt HTTP-01 challenge
ufw allow 443/tcp      # Caddy HTTPS (dashboard UI + node REST)
ufw enable
```

Apply the same intended ingress rules to the DigitalOcean cloud firewall. Docker-published ports may bypass UFW forwarding rules; use the cloud firewall or Docker-aware host filtering rather than treating UFW alone as the exposure boundary.

### 3.4 Install Docker & Docker Compose

Use Docker's official install script — this installs Docker Engine, CLI, and the Compose plugin (v2) together. Do **not** use `apt install docker.io` or `apt install docker-compose`, which are outdated Debian packages that lack Compose v2 and `pull_policy` support.

```bash
# Remove any old Debian-packaged Docker (if present)
sudo apt remove -y docker.io docker-compose 2>/dev/null

# Install Docker from the official repository
curl -fsSL https://get.docker.com | sh

# Add your user to the docker group (avoids needing sudo for docker commands)
sudo usermod -aG docker deploy

# Verify both Docker and Compose v2 are installed
docker --version
docker compose version   # Must show "Docker Compose version v2.x.x"
```

Log out and back in as `deploy` for the group change to take effect.

If `docker compose version` fails, install the plugin manually:

```bash
sudo mkdir -p /usr/local/lib/docker/cli-plugins
sudo curl -SL https://github.com/docker/compose/releases/latest/download/docker-compose-linux-$(uname -m) \
  -o /usr/local/lib/docker/cli-plugins/docker-compose
sudo chmod +x /usr/local/lib/docker/cli-plugins/docker-compose
```

### 3.5 Reconnect as the deployment user

Reconnect over SSH as `deploy` after the Docker group change. Run the deployment steps below as that user; use `sudo` only where shown. Membership in the Docker group grants root-equivalent control of the host. Kernel tuning is done after the repository has been cloned.

---

## 4. Deploy the Node

### 4.1 Clone the deployment repo

```bash
git clone https://gitlab.com/quip.network/nodes.quip.network.git ~/app
cd ~/app

# Optional, Linux host networking tuning (BBR/fq):
sudo ./scripts/sysctl-tune.sh
```

The tuning script writes `/etc/sysctl.d/99-quip.conf` and applies system sysctls; review it before running on a shared host.

### 4.2 Copy the current config template

```bash
cp config/quip-miner.toml data/config.toml
```

Do not copy the legacy `data/config.cpu.toml` or `data/config.cuda.toml`: their `[global]` schema is rejected by the v0.3 coordinator. There is no `data/config.qpu.toml` template.

### 4.3 Configure the node

Edit the copied `data/config.toml`; keep its `[miner]`, backend and `[dashboard]` sections:

- Set `node_name` to a public telemetry name.
- Replace `public_host` with `mynode.example.com` and set `public_port = 20049`, the front-door port exposed by this stack. The example IP and port are not your deployment’s address.
- Keep `[miner].validators` pointed at the bundled validator and `[dashboard].listen = "0.0.0.0:8086"` for the Caddy proxy.
- CPU: keep `[cpu]`. CUDA: enable `[cuda.0]` (NVIDIA GPU, drivers and container runtime required); keep `[cpu]` only if you also want CPU mining.
- D-Wave: enable `[dwave]`, configure its budget, and provide `DWAVE_API_TOKEN` and an appropriate `DWAVE_API_SOLVER` in `.env`. Keeping a CPU backend lets the coordinator use it when QPU access is unavailable.

See [README Setup](README.md#setup) and [`config/config.example.toml`](config/config.example.toml) for the full current schema. The old `[global]`, miner QUIC peers, `secret`, and miner-managed TLS settings do not apply to this coordinator.

### 4.4 Configure environment variables

```bash
cp env.example .env
# Leave PUID/PGID unset: all three containers use 1000:1000.
chmod 600 .env
```

Keep `PUID`/`PGID` unset, or explicitly set both to `1000`. The validator and dashboard honour these variables; the miner does not and recursively owns all of `data/` as 1000:1000 on every start. That includes the validator database and dashboard logs, so mapping only the other containers to a different host user creates conflicting ownership. If `deploy` has a different uid, use `sudoedit data/config.toml` when needed. The dashboard rejects zero IDs. See [README ownership guidance](README.md#3-configure-credentials).

Edit `.env`:

```bash
# DNS name the droplet answers on. Caddy uses this for automatic Let's Encrypt
# TLS; must match the A record from step 2 and be reachable on port 80.
# The comma-separated form is required in production so one cert covers both
# :443 (default HTTPS) and :20049 (the Quip API port).
QUIP_HOSTNAME=mynode.example.com, mynode.example.com:20049

# Email registered with Let's Encrypt (required when QUIP_HOSTNAME is a DNS name).
CERT_EMAIL=admin@example.com

# D-Wave API token (QPU only)
DWAVE_API_TOKEN=
DWAVE_API_SOLVER=
```

`.env` is docker compose's interpolation source, not a blanket container env file — a variable only reaches a container when `docker-compose.yml` wires it through an `environment:` entry (see `env.example` for the documented knobs).

### 4.5 Start the node

```bash
# CPU node
docker compose --profile cpu up -d

# CUDA GPU node
docker compose --profile cuda up -d
```

QPU / D-Wave mining runs under the `cpu` profile. Enable `[dwave]` only (the `[qpu]` name is an alternative, not a second required table), configure its budget, and set `DWAVE_API_TOKEN` plus an appropriate `DWAVE_API_SOLVER`. The v0.3 coordinator launches the configured backends on restart.

Choose one miner profile. Each command brings up the miner, the local `quip-validator`, and `quip-dashboard`. A fresh archive sync can take hours; see [Initial sync](README.md#initial-sync). The dashboard container runs Caddy, which provisions a Let's Encrypt cert for `QUIP_HOSTNAME` on first startup and serves both the dashboard SPA (at `/`) and node REST (at `/api/v1/*`) over HTTPS. Open your browser to `https://mynode.example.com/`.

Caddy's certs persist in the `quip-caddy-data` named volume; renewals happen automatically (no cron or sidecar needed).

The dashboard is always bundled with the `cpu` and `cuda` profiles — the v0.1 `-nodash` profile variants no longer exist.

### 4.6 Set up auto-updates

Use the repository’s profile-detecting updater rather than a separate hand-written cron line:

```bash
./cron.sh --install
```

It checks hourly and writes `data/update.log`. The installing user needs Docker access and permission to write that file. The miner re-owns `data/` as 1000:1000; if `deploy` has a different uid, use a suitably authorized user (for example `sudo ./cron.sh --install`) and ensure that user also has any required registry credentials. Do not redirect an unprivileged cron job to an unprovisioned `/var/log/quip-update.log`: failure to open the log prevents the update command from running.

Remove the job with `./cron.sh --uninstall` under the same user. The updater checks moving tags via `pull_policy: always` and uses `--remove-orphans` to remove superseded services.

---

## 5. Registry Authentication

The Quip node images are hosted on GitLab Container Registry. If the registry requires authentication:

```bash
docker login registry.gitlab.com
```

This creates `~/.docker/config.json`. The cron job inherits these credentials from the user's Docker config.

---

## 6. TLS Certificates

Caddy manages TLS for the HTTP(S) front-door automatically:

1. `QUIP_HOSTNAME` in `.env` is a DNS name that resolves to this droplet
2. `CERT_EMAIL` in `.env` is set
3. Port 80 is reachable from the internet (ACME HTTP-01 challenge — already open from step 3.3)

Caddy provisions a cert via **Let's Encrypt** on first startup (ZeroSSL as automatic fallback if LE fails), serves HTTPS on 443, redirects HTTP→HTTPS, and renews on its own internal timer. Certificates persist in the `quip-caddy-data` named volume.

To pin ZeroSSL as the primary issuer, mount your own Caddyfile over `/etc/caddy/Caddyfile` in `docker-compose.override.yml` and optionally set `ZEROSSL_API_KEY` in `.env` for pre-provisioned EAB credentials.

Validator peer traffic uses libp2p on `30333/tcp`; compose also publishes `30333/udp`. Port `20049/tcp` is Caddy’s HTTP(S) front door; the old miner QUIC/TOFU `trust.db` setup does not apply to this stack.

For DNS-01 challenges, alternate CAs (Let's Encrypt, Buypass), or other advanced options, mount your own Caddyfile over `/etc/caddy/Caddyfile` in `docker-compose.override.yml` — see the [Caddy docs](https://caddyserver.com/docs/automatic-https).

---

## 7. Maintenance

| Task | Command |
|------|---------|
| View node logs | `docker compose logs -f cpu` (or `cuda`; D-Wave uses `cpu`) |
| View dashboard logs | `docker compose logs -f dashboard` |
| View Caddy / TLS logs | `docker compose logs -f dashboard` |
| View auto-update logs | `tail -f data/update.log` |
| Restart after config change | `docker compose restart cpu` |
| Restart after .env change | `docker compose --profile cpu up -d --force-recreate` |
| Force pull & redeploy | `docker compose pull cpu && docker compose up -d cpu` |
| Stop everything | `docker compose --profile cpu down` |
| Stop & remove named volumes | `docker compose --profile cpu --profile faucet down -v` — deletes named volumes, including TLS state; bind-mounted chain/miner/dashboard data remains. Back up first. |
| Update server packages | `sudo apt update && sudo apt upgrade -y` |
| Check disk usage | `df -h && docker system df` |
| Prune unused Docker objects | `docker system prune -af` |
| Edit config | `nano data/config.toml && docker compose restart cpu` |
| Edit env vars | `nano .env && docker compose --profile cpu up -d --force-recreate` |
| Inspect cert (live) | `openssl s_client -connect mynode.example.com:443 -servername mynode.example.com -brief </dev/null` |
| Restart dashboard/Caddy | `docker restart quip-dashboard` — not a forced certificate renewal. Caddy renews automatically; its admin API is disabled. |

---

## 8. Optional Enhancements

### Automated Backups

Do not use a live `tar` of only `data/` as a complete node backup. Stop the stack for a consistent copy, or use each database’s supported snapshot procedure. Include:

- `data/` (miner signing key/config, validator database, session keystore and node identity);
- `dashboard-data-120/` (dashboard database and indexed files);
- the `quip-caddy-data` and `quip-caddy-config` named volumes;
- `.env` and any local Compose/Caddy overrides, which may contain credentials.

Create archives in a private directory, restrict access, and encrypt them **before** uploading to Spaces or another off-host destination. Configure private storage and retention explicitly. Restart services after the consistent snapshot and test a restore on an isolated host before relying on scheduled backups. Never publish signing material or put plaintext archives in a shared temporary directory. Scheduling and storage tooling must preserve these guarantees; this guide does not provide a complete backup implementation.

### Monitoring

- **DigitalOcean Monitoring:** Free, built-in — enable it on the Droplet dashboard for CPU/memory/disk alerts.
- **Container-level:** Use `docker stats` or add cAdvisor to the compose stack for per-container metrics.
