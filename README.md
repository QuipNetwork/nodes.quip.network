# Quip Network Node - Docker Deployment

> **Aglais relaunch (spec 120).** Aglais restarted from a fresh genesis on runtime spec 120. This repo joins the new chain by default. Existing operators: see [Aglais relaunch (spec 120)](#aglais-relaunch-spec-120).

> **Upgrading from v0.1?** See [Upgrading from v0.1](#upgrading-from-v01) below — the miner config schema changed, container/image names changed, and the substrate validator now owns p2p. There's a one-time `make updateconfig` step plus a few docker compose differences worth scanning before you bring things up.

Quick-start Docker Compose deployment for Quip Network nodes. It supports CPU and CUDA (GPU) mining, with a bundled Substrate-based validator and an optional faucet sidecar. Each profile brings up the telemetry dashboard, which runs Caddy and its own embedded database, for a single-URL monitoring UI with automatic TLS out of the box.

## Architecture

```
Internet
  ├─ 80/tcp  → quip-dashboard (Caddy; TLS mode: auto-redirect to :443)
  ├─ 443/tcp → quip-dashboard (Caddy) ─┬─ /rpc/*        → quip-validator:9944  (substrate RPC)
  │                                    ├─ /api/faucet/* → quip-faucet:8087     (faucet profile)
  │                                    ├─ /api/v1/*     → quip-miner:8086      (miner telemetry)
  │                                    ├─ /files/*      → indexer data files
  │                                    └─ /*            → dashboard SPA + API
  ├─ 20049/tcp → quip-dashboard (same routes as :443; the canonical Quip API port)
  └─ 30333/tcp → quip-validator (substrate libp2p, bundled into cpu/cuda profiles; compose also publishes 30333/udp)
```

The stack runs three images: the validator, the miner, and the dashboard. The dashboard container runs Caddy, the syslog-ng log collector, and the dashboard backend under one supervisor. It stores its index in an embedded Turso database at `dashboard-data-120/dashboard.db`.

Caddy is the single front door for HTTP/WS traffic; libp2p binds `:30333` directly on the validator container. The miner connects outbound to substrate RPC and serves its telemetry REST API on the compose network; it has no public peer/QUIC listener or directly published host port. Substrate RPC is at `/rpc`, faucet at `/api/faucet/*`, miner telemetry at `/api/v1/*`, dashboard SPA at `/`. All four are served on **both** `:443` and `:20049` in TLS mode, or on `:20049` HTTP-only in dev mode. `:80` is used for ACME HTTP-01 challenges and auto-redirects to `:443`.

**Inbound ports** every public deployment should open: `:20049` (Caddy — required for the dashboard/RPC/telemetry surface), `:30333/tcp+udp` (libp2p peer dials — strongly recommended so other validators can connect inbound and your node can be a useful peer), and `:80`+`:443` (Caddy TLS — only if you want HTTPS via HTTP-01 ACME). Without `:30333`, your validator still mines and gossips outbound through the bootnodes, but won't accept inbound peer dials — you become a leaf in the mesh rather than a participating peer.

Verify your ports are open from the public internet via [`check.quip.network`](https://gitlab.com/quip.network/check.quip.network) — run the curls from the host itself; the service uses the caller's source IP so you can't misdirect it at a different target:

```bash
curl -sS https://check.quip.network/checkport?port=20049
curl -sS https://check.quip.network/checkport?port=30333
curl -sS https://check.quip.network/checkport?port=80    # only if using HTTP-01 ACME
curl -sS https://check.quip.network/checkport?port=443   # only if using HTTPS
```

Each returns `{"reachable": true, …}` or `{"reachable": false, "error": "…"}`.

## Aglais relaunch (spec 120)

Aglais restarted from a fresh genesis, `0xc7145a3f75f272fd19d27cf4466567f6fd893b87098d6b604078d467590b0e54`, on runtime spec 120 (validator v0.5.0-rc2). The chain name, chain id, bootnodes, and faucet stay the same. What changes on the host:

- The validator base path is `data/aglais-120-chain-db`. The chain id is still `quip_testnet`, so the new spec would open the old database and reject it on genesis mismatch.
- The dashboard data directory is `dashboard-data-120`. Its index binds to the first genesis it sees, so the old one cannot serve the new chain.
- The miner funds and registers its account again on the new chain, through the faucet, on its first start. This needs no action while `faucet_url` in `data/config.toml` names `https://faucet.aglais.quip.network`.
- Aglais mines the dimer1200 family topology, which only `quip-cpu-otsuka` and `quip-cpu-dimer` take. Set `binary = "quip-cpu-otsuka"` under `[cpu]` in `data/config.toml`; a miner left on `quip-cpu-sa` logs `GeneratorUnsupported` and mines nothing.
- Session keys live in the keystore under the base path, so a validator that holds them inserts them again. Bootnode operators also copy `node-key` into the new base path. See [docs/testnet-deployment.md](docs/testnet-deployment.md).

```bash
docker compose --profile cpu down    # or cuda
git pull
docker compose --profile cpu up -d   # or: make testnet PROFILE=cpu
```

`up -d` creates both directories and syncs the new chain from genesis, see [Initial sync](#initial-sync). The spec-119 chain's `data/aglais-119-chain-db` and `dashboard-data-119` stay in place, as do `data/aglais-chain-db` and `dashboard-data` from before October if the host is older, and nothing reads them. Once the new node has synced, delete the spec-119 pair, and remove the older pair the same way if it is still there:

```bash
trash data/aglais-119-chain-db dashboard-data-119   # or: rm -rf data/aglais-119-chain-db dashboard-data-119
```

## Upgrading to Aglais

Aglais is the Quip test network, in the way Sepolia is the Ethereum test network. Its token is `AGLS`. It replaced the previous testnet, which is retired. This section moves a node from that testnet to Aglais. This repo joins Aglais by default. Runtime upgrades happen on chain: query a synced node with `state_getRuntimeVersion` rather than inferring the runtime from an image tag.

What changed on the host:

- `chain-specs/aglais-network.json` replaces `chain-specs/quip-testnet.json`. Genesis is `0xc7145a3f75f272fd19d27cf4466567f6fd893b87098d6b604078d467590b0e54`. Bootnodes are `bootnode-{1,2,3}.aglais.quip.network`.
- The validator base path moved from `data/validator-data` to `data/aglais-120-chain-db`. Aglais keeps the chain id `quip_testnet`, so the new spec would open the old database and reject it on genesis mismatch. A fresh directory keeps the two apart.
- Both image channels, `stable` and `beta`, run Aglais, and `QUIP_VALIDATOR_TAG` overrides `CHANNEL` for the validator. Run `make show-channel` to see the exact tag. Channels are moving tags: record the pulled image digest for build provenance. Do not use `latest` as a release pointer.
- The faucet is `https://faucet.aglais.quip.network`. The miner funds and registers itself again on the new chain, so `faucet_url` in `data/config.toml` must point at the Aglais faucet. Fresh installs get it from `config/quip-miner.toml`, which compose mounts over the miner image's first-run template.
- The dashboard keeps its index in `dashboard-data-120`, a new directory, so it starts clean on Aglais.

Steps:

```bash
git pull --ff-only
docker compose --profile cpu down    # or cuda; stop before migrating
# Back up data/, the dashboard data directory, .env and TLS volumes first.
make updateconfig                    # native Python 3.11+, needs write access
# Review public_host/public_port, backend and faucet settings before restart.
docker compose --profile cpu up -d --remove-orphans
```

The converter does not add missing `[miner].public_host` or `public_port`. Set a reachable host and `public_port = 20049` (or your actual externally exposed port) before restarting. If the fixed-1000 container ownership prevents a native conversion, use a suitably privileged Python 3.11+ invocation or the [Docker fallback](#3-convert-dataconfigtoml), preserving custom `.env` values as described there. Do not re-own a running validator database.

`up -d` creates `data/aglais-120-chain-db` and syncs Aglais from genesis. Check the finite startup gate and progress under [Initial sync](#initial-sync).

The miner keystore at `data/keystore.json` still loads, but the Aglais v0.3 miner signs with the H4 suite and derives a different on-chain account from the same seed. The miner funds and registers that new account itself on first start against Aglais, through `faucet_url`. The `ss58` field inside `keystore.json` is stale metadata from the H3 era and is no longer the account the miner uses. Read the live account from the dashboard or from `QuantumPow.Miners`, not from the file.

Nothing from the retired network is deleted for you. The old chain database stays at `data/validator-data` and the old dashboard index stays in the `quip-pgdata` volume. Delete both when you no longer need them:

```bash
trash data/validator-data          # or: rm -rf data/validator-data
docker volume rm quip-pgdata
```

If `.env` pins `QUIP_VALIDATOR_TAG` to a pre-Aglais tag, delete the line. A pin holds the stack on an image that cannot run this chain.

Bootnode operators: copy `node-key` into the new base path and insert the rotated session keys. See [docs/testnet-deployment.md](docs/testnet-deployment.md).

### Upgrading to the embedded dashboard

The dashboard image now runs Caddy, the log collector, and its own database. The `caddy`, `postgres`, and `quip-syslog` services are gone. After you pull this version, run `up` once with `--remove-orphans`. The old containers otherwise keep ports 20049, 80, 443, and 5514 and the dashboard cannot start:

```bash
docker compose --profile cpu up -d --remove-orphans
```

`make testnet` and `cron.sh` pass `--remove-orphans` for you. Watchtower does not add or remove services, so a node that only Watchtower updates needs this command once.

The dashboard rebuilds its index from genesis into `dashboard-data-120/dashboard.db`. Existing TLS certificates carry over. When the new dashboard is up, delete the old Postgres volume:

```bash
docker volume rm aglais-pgdata
```

## Upgrading from v0.1

The v0.2 stack replaces the v0.1 P2P mesh with a substrate validator + RPC-client miner. That changes the binary (`quip-node` → `quip-miner`), the image names (`quip-network-node-{cpu,cuda}` → `quip-miner-{cpu,cuda}`), the compose services (`qpu` collapsed into `cpu` + a `[qpu]` config section; new `quip-validator` and `quip-faucet` services), and the config schema (`[global]` → `[miner]`, P2P/TLS keys removed, `validators` + `signer_key` required). Full schema diff in [CHANGELOG.md](CHANGELOG.md).

### 1. Stop and remove the v0.1 containers

The v0.1 container names (`quip-cpu`, `quip-cuda`, `quip-qpu`, `quip-dashboard`, `quip-postgres`, `quip-caddy`) may remain after updating the checkout: the dashboard image now runs Caddy and the log collector itself, and keeps its index in an embedded database instead of Postgres. A plain `docker compose down` from the new tree will not necessarily reach retired services. Stop and remove them explicitly first — `|| true` makes this safe to copy/paste even if some containers don't exist on your host:

```bash
docker stop quip-cpu quip-cuda quip-qpu quip-dashboard quip-postgres quip-caddy 2>/dev/null || true
docker rm   quip-cpu quip-cuda quip-qpu quip-dashboard quip-postgres quip-caddy 2>/dev/null || true
```

Your data is in bind mounts (`./data/`, `./dashboard-data-120/`) and volumes (`quip-caddy-data`, `quip-caddy-config`, plus `aglais-pgdata` if you have not yet deleted the pre-embedded dashboard's Postgres volume), so removing containers is non-destructive.

### 2. Update the deployment checkout

```bash
git pull --ff-only
```

Pull the branch or release you deploy from. Do not merge the obsolete `v0.2` branch into a current checkout. Review local Compose overrides before starting services.

Review `docker-compose.yml` and `env.example` against your local `.env`:

- **New env vars** you'll want to set before the first start: `QUIP_MINER_CPUSET`, `VALIDATOR_NAME`, `CERT_EMAIL`.
- **Image tag vars** (`QUIP_MINER_TAG`, `QUIP_VALIDATOR_TAG`, `QUIP_DASHBOARD_TAG`, `QUIP_FAUCET_TAG`) are unset by default. `CHANNEL` names the tag instead, and every image publishes both `beta` and `stable`. Both channels run Aglais: `stable` follows releases, and `beta` follows releases and release candidates, so the two can point at the same image. Set a tag var only to pin an exact version, and note that a stale pin holds the stack on an old build. `make show-channel` prints image references, not the immutable build behind a moving tag. Record image digests after pulling.
- **Removed env vars** — delete these from your `.env` if present (they're no longer consumed by v0.2 and only clutter the file):
  - `QUIP_NODE_URL` — superseded by `QUIP_VALIDATOR_RPC_URLS` (chain indexing only; comma-separated substrate WS URLs). `QUIP_MINER_REST_URL` separately controls the dashboard’s miner REST connection.
  - `QUIP_NODE_TOKEN` — removed; bearer-token access control moved out of the dashboard image into the deployment layer (reverse-proxy auth, network policy).
- **Repointing for miner-only nodes**: if your `.env` had `QUIP_NODE_URL=https://cpu-1.nodes.quip.network` (or similar single-host), the v0.2 equivalent is `QUIP_VALIDATOR_RPC_URLS` pointing at a public full node's substrate WS endpoint, such as the Aglais bootnodes (comma-separated if you want failover across multiple validators):
  ```
  QUIP_VALIDATOR_RPC_URLS=wss://bootnode-1.aglais.quip.network:20049/rpc,wss://bootnode-2.aglais.quip.network:20049/rpc,wss://bootnode-3.aglais.quip.network:20049/rpc
  ```

### 3. Convert `data/config.toml`

> ⚠️ **For a stopped v0.1 migration only, make sure your shell user can move every file in `data/`.** The converter moves the v0.1 contents into `data/.v0.1_backup/` and will fail with a `PermissionError` if your user cannot move an entry there (commonly the case if your v0.1 node ran the container as root). Run this once before the converter:
>
> ```bash
> sudo chown -R "$(id -u):$(id -g)" data/
> ```
>
> Skip if your `data/` is already owned by your shell user (e.g., you've been running v0.1 with `PUID=$(id -u)`).

Choose a converter based on the configuration you need to migrate. The native and Docker paths are not equivalent:

```bash
# Native — needs Python 3.11+ on the host
make updateconfig

# Docker fallback — for Python < 3.11 (e.g. Ubuntu 22.04 ships 3.10)
make updateconfig-docker

# Or call the script directly
python3 scripts/upgrade-config.py data
```

Defaults to `./data`; override with `DATA=/path/to/data`. The converter:
- moves every entry in `data/` (including your old `config.toml`) into `data/.v0.1_backup/`
- writes a fresh `data/config.toml` in v0.3 shape, carrying over `node_name`, `public_host`, `public_port`, `log_level`, `node_log` and preserving backend tables (`[cpu]`, `[gpu]`, `[cuda.N]`, `[qpu]`, `[dwave]`, …) verbatim
- moves the REST surface into `[dashboard]`. At quip-solver `v0.3.9`, the old `[miner].rest_host` and `[miner].rest_port` keys are ignored, not independently rejected. A missing backend causes rejection and may produce a diagnostic mentioning those old keys. The converter pins `listen` to `0.0.0.0:8086` because the dashboard image's Caddyfile proxies `/api/v1/*` to `quip-miner:8086`. It carries no v0.1 value over: those deployments often set `rest_port = 443` so the miner served TLS itself, which leaves Caddy's upstream unreachable
- adds `binary = "quip-cpu-sa"` to a `[cpu]` table that has none. v0.3 selects the miner variant with this key
- warns when a QPU (`[dwave]`/`[qpu]`) is the only backend. A QPU rejects every job while its access-time budget is spent, and the coordinator drops a rejected job when nothing else can take it, so such a node mines nothing between refills. Adding `[cpu]` absorbs the rejections
- warns when the config names no mining backend at all. v0.3 refuses to start without one of `[cpu]`, `[cuda.N]`, `[metal]`, `[dwave]`/`[qpu]`, and the converter reports this rather than choosing your hardware for you
- defaults `validators = ["ws://quip-validator:9944", "ws://127.0.0.1:9944"]` — the bundled local validator, then a loopback fallback for a native or host-network deployment. In this bridge-networked stack, loopback means the miner container itself, not the Docker host. These match the coordinator's own built-in default. The first entry peers with the Aglais bootnodes via libp2p on `:30333`, so the pair is correct out of the box and does not need editing
- sets `faucet_url = "https://faucet.aglais.quip.network"` so the miner's first-boot self-bootstrap (register + fund) works
- defaults `signer_key = "/data/keystore.json"` — the entrypoint auto-generates the hybrid keystore on first start if `data/keystore.json` does not exist, and reuses an existing one
- warns loudly about dropped `[global].port` / `[global].listen` (semantics flipped from QUIC peer to telemetry REST — the v0.2 loader would silently alias these, but that risks exposing the REST API on what used to be the peer port)

**Review the result before starting the stack.** The converter preserves legacy backend tables, but preservation does not make them valid v0.3 backends. In particular, replace `[gpu]` with the desired `[cuda.N]` sections; see the reference’s [removed-key notes](config/config.example.toml). The converter also copies `[dwave]` as it is: if it still has the daily-pool budget keys (`daily_budget`, `min_block_budget`, `budget_cap`, `initial_budget`), which quip-solver v0.3.5 replaced, replace them with the monthly `budget` and `budget_reset_day`. The converter does not add missing `[miner].public_host` or `public_port`: set your reachable host and `public_port = 20049` (or your actual external port) by hand. Verify the backend before restart.

For an existing **`[miner]` config**, the native converter can harvest `QUIP_VALIDATORS` and `QUIP_FAUCET_URL` from the sibling `.env` before removing those obsolete lines. Both paths backfill missing values, move REST settings into `[dashboard]`, add a missing CPU `binary`, and repoint the retired faucet. The TOML backup is `data/config.toml.pre-backfill.bak`; native env cleanup uses `.env.pre-config-driven_backup`.

**The Docker fallback cannot see `.env`.** For an existing `[miner]` config, copy any custom validators/faucet settings into the TOML before using it. It neither harvests those values nor migrates `.env`, because only `data/` is mounted. For a **v0.1 `[global]` config**, preserve your custom settings separately, convert first, then put them in the generated `[miner]` table before startup. Do not add a second `[miner]` table to a `[global]` file: the converter rejects that ambiguous schema. The v0.1 path uses defaults rather than harvesting the old miner env values.

On the native v0.1 path, `.env` migration backs up to `.env.v0.1_backup`, removes `QUIP_NODE_URL`/`QUIP_NODE_TOKEN`, and adds a commented `QUIP_VALIDATOR_RPC_URLS` placeholder. The Docker path requires that cleanup by hand. The script’s `--no-env-file` option skips both reading and migrating `.env`; `--env-file PATH` chooses a different file.

**Preserve an auto-funding opt-out with `faucet_url = ""`.** Put it in an existing `[miner]` table before conversion, or in the generated table immediately after v0.1 conversion, before any startup or second conversion. A native backfill with `QUIP_FAUCET_URL=` leaves the TOML key absent and strips the env variable; a second run then inserts the Aglais faucet. The Docker fallback cannot see that env opt-out even on its first run. An explicit empty TOML value survives repeated conversion and disables auto-funding; the account must be funded separately.

[`config/config.example.toml`](config/config.example.toml) documents the current schema. Migration is not a guarantee that every legacy backend option remains supported.

### 4. Decide on the ACME challenge type

Caddy auto-provisions a Let's Encrypt cert for `QUIP_HOSTNAME` in production mode. Two ways it can prove control of the DNS name:

| Challenge | What you need | When to pick |
|---|---|---|
| **HTTP-01** (default) | Port **80** reachable from the public internet | Simplest. Works out of the box with the dashboard image. Required if you can't or won't share DNS API credentials with the host. |
| **DNS-01** | A dashboard image built with your DNS provider's Caddy plugin compiled in (`caddy-dns/cloudflare`, `caddy-dns/route53`, `caddy-dns/digitalocean`, …) and DNS-API credentials wired into the `dashboard` service via a `docker-compose.override.yml` `environment:` entry (values can live in `.env`, but must be wired through — `.env` alone does not reach containers) | Required if your host cannot bind `:80` (firewalled, port already taken, behind a NAT without port-forward). Also supports wildcard certs. |

For HTTP-01, no extra config — just make sure `:80` is open and `CERT_EMAIL` is set in `.env`. For DNS-01, build a dashboard image with your provider's Caddy plugin compiled in (see [Caddy's DNS challenge docs](https://caddyserver.com/docs/automatic-https#dns-challenge)), and add the appropriate `tls { dns <provider> }` block to the Caddyfile you mount over `/etc/caddy/Caddyfile` in `docker-compose.override.yml`. The plumbing is out of scope for this repo because the credential surface is provider-specific.

### 5. Bring the current stack up

```bash
# CPU miner + bundled local validator + dashboard
docker compose --profile cpu up -d

# CUDA miner + bundled local validator + dashboard
docker compose --profile cuda up -d

# For a local dev chain and its dev-funded faucet, use the separate
# disposable checkout described under "Local dev chain" below.
```

Both `cpu` and `cuda` profiles bundle a local substrate validator by default — there's no separate validator profile anymore. The first start pulls the images of the profiles you start, at the `CHANNEL` tag or a per-image tag variable, and auto-generates `data/keystore.json` for the miner if it does not exist yet. The miner self-bootstraps on startup: it funds the new account via the Aglais faucet (`https://faucet.aglais.quip.network`, set as `faucet_url` in the seeded `data/config.toml`) and registers it in the chain's `QuantumPow.Miners` map before it starts producing proofs. Set `[miner].faucet_url = ""` in `data/config.toml` (and restart) to opt out if you have funded the account yourself. Keeping the explicit empty value also preserves the opt-out across converter runs.

Check it came up cleanly:

```bash
docker compose --profile cpu ps
docker compose logs -f cpu              # miner
docker compose logs -f quip-validator   # validator
```

Then visit the dashboard at `http://localhost:20049/` (dev) or `https://<your-hostname>/` (production).

### CUDA / GPU mining and NVIDIA MPS

For hardware SM sharing across miner processes the CUDA miner uses [NVIDIA MPS](https://docs.nvidia.com/deploy/mps/) (Multi-Process Service). MPS is a **host** facility — a control daemon runs on the host and exposes a pipe directory (`/tmp/nvidia-mps`) that the container joins via `ipc:host`. Without it the miner logs `MPS not active in container — using software nonce reduction only` and runs in a degraded fallback; it does **not** fail. MPS is unsupported under WSL2 / Docker Desktop.

`make testnet PROFILE=cuda` starts the host MPS control daemon for you (the `require-mps` target) before bringing the stack up, on supported hosts; a failure only warns and does not prevent the stack from starting:

```bash
make testnet PROFILE=cuda
```

The `cuda` service in `docker-compose.yml` is already wired for this (`ipc:host`, `pid:host`, the `/tmp/nvidia-mps` bind-mount, and the `CUDA_MPS_*` env). If you bring the stack up with raw `docker compose --profile cuda up -d` instead of `make`, start the daemon on the host yourself first (may require root):

```bash
sudo nvidia-cuda-mps-control -d
```

Set `QUIP_GPU_UTILIZATION` in `.env` to cap each miner's GPU SM share (`CUDA_MPS_ACTIVE_THREAD_PERCENTAGE`); default `100`, use `100/N` for `N` miners sharing one GPU. If the NVIDIA driver's MPS utilities aren't installed, `make testnet PROFILE=cuda` warns and continues with the software fallback.

### Rollback

If you need to undo the conversion: the converter moved everything that was in `data/` into `data/.v0.1_backup/`, and backed up `.env` to `.env.v0.1_backup` if it migrated it. Stop the current stack, then put both back (on a host where your uid is not 1000, the miner has re-owned `data/`, so these may need `sudo`):

```bash
docker compose --profile cpu down   # or cuda
rm data/config.toml
cp -a data/.v0.1_backup/. data/
mv .env.v0.1_backup .env   # only if the converter migrated .env
```

Files the v0.2 stack created in `data/` since the conversion stay in place. Keep `data/.v0.1_backup/` until the v0.1 node runs again.

The v0.1 containers can be re-created from a v0.1 checkout of this repo (`git checkout main` if `main` still points at the v0.1 line, or `git checkout <pre-v0.2-sha>`). Bind-mounted data survives across both stacks.

## Setup

### 1. Copy the config template

```bash
cp config/quip-miner.toml data/config.toml
```

`config/quip-miner.toml` is the v0.3 miner template. If `data/config.toml` is missing, the miner seeds it from this same file on first start, but configure the copied template before startup so the first run does not advertise an example endpoint.

### 2. Configure the node

Edit `data/config.toml`:
- Uncomment `node_name` and set it for telemetry display.
- Replace `[miner].public_host = "203.0.113.10"` with your reachable public IP or hostname, and set `public_port` to your externally exposed HTTP(S) front-door port (normally `20049` for this stack). These required keys are already present in the template, so leaving the example values does not fail parsing, but it advertises the wrong endpoint. Compose does not publish the template’s port `20050`.
- For CUDA GPU mining (requires NVIDIA GPU + drivers): uncomment the `[cuda.0]` section, and comment out `[cpu]` unless you also want to mine on the CPU.
- For QPU (D-Wave): uncomment the `[dwave]` section, set `budget` to your monthly Leap allotment and `budget_reset_day` to your billing reset day, and set `DWAVE_API_TOKEN` in step 3. The template documents both keys.

`[miner].validators` defaults to `ws://quip-validator:9944` — the bundled local validator. Leave it alone; it peers with the canonical testnet bootnodes via libp2p (see the chain spec's `bootNodes`).

### 3. Configure credentials

```bash
cp env.example .env
# Leave PUID/PGID unset: the bundled stack defaults to 1000:1000.
```

Then edit `.env` and set `QUIP_HOSTNAME`:

| Mode | `QUIP_HOSTNAME` value | What you get |
|---|---|---|
| Dev / local | `:20049` (default) | HTTP on `:20049` only, no TLS. |
| Production | `node.example.com, node.example.com:20049` | Auto-TLS on `:443` + `:20049`, `:80` auto-redirects to `:443`. |

The comma-separated production form is required so a single Let's Encrypt cert covers both ports. Port 80 must be reachable from the internet during cert provisioning and every renewal.

Also set:
- `CERT_EMAIL` — required when running in TLS / production mode.
- `DWAVE_API_TOKEN` — required only for QPU / D-Wave mining. Set `DWAVE_API_SOLVER` too on a real QPU: without it the Ocean SDK picks your account default, which may not be the Advantage2 system the chain topology targets. `DWAVE_API_KEY` is the old name and still maps forward, but nothing reads it directly.
- `QUIP_VALIDATOR_TAG`, `VALIDATOR_NAME` — see `env.example` for the validator and faucet sections.

Keep `PUID` and `PGID` unset, or set both to `1000`, for the bundled stack. The validator and dashboard honour these variables and recursively chown their data directories on start. The miner does not read them: its `quip` user is fixed at 1000:1000 and it recursively chowns all of `./data`, including the validator’s `aglais-120-chain-db` and the dashboard’s `logs` subdirectories, on every start. Different IDs make the containers change ownership of shared files underneath each other. The dashboard’s separate `./dashboard-data-120` directory is outside the miner mount. On Linux hosts whose user is not uid 1000, editing files under `data/` may require `sudoedit`; changing `PUID` does not make the miner’s files belong to your host user. Do not use zero: the dashboard rejects `PUID=0` or `PGID=0`.

> **macOS (Docker Desktop):** leave `PUID`/`PGID` unset; do not copy your host uid/gid into them. On macOS your user's gid is usually 20 (`staff`), which already exists inside the validator image, so the validator exits with `groupmod: GID '20' already exists`. In testing on Docker Desktop for macOS (arm64), files the containers wrote under `./data/` showed as owned by the macOS user, so the 1000 defaults still left them editable. Docker Desktop also could not chown the socket the dashboard leaves at `syslog-ng/control` in its data directory (`dashboard-data-119` in that test, `dashboard-data-120` now), so while that socket was left over from an earlier run, the dashboard failed to start with `chown: changing ownership of '/data/syslog-ng/control': Invalid argument`. That included Docker's automatic restart when the dashboard exited on its own, which left it in a restart loop. Remove that file before you start the stack again, or while the dashboard is looping:
>
> ```bash
> rm -f dashboard-data-120/syslog-ng/control
> ```

> **Note:** `.env` is docker compose's interpolation source, not a blanket container env file. A variable only reaches a container when `docker-compose.yml` explicitly wires it through an `environment:` entry — custom variables you add to `.env` are invisible to containers unless you also wire them via a `docker-compose.override.yml`.

### 4. (Recommended) Tune the host kernel

Apply BBR + fair-queueing + no slow-start-after-idle on the host — improves throughput for long-lived TCP and is required for BBR's packet pacing:

```bash
sudo ./scripts/sysctl-tune.sh
```

Idempotent. Writes `/etc/sysctl.d/99-quip.conf` and runs `sysctl --system`. Needs kernel ≥ 4.9 (every supported Ubuntu LTS qualifies).

### 5. Start

Two primary profiles are available. The base file boots the **live Quip Testnet** unless an operator override changes it — the dev-chain override is opt-in (see [Local dev chain](#local-dev-chain) below).

| Profile | Includes | Notes |
|---|---|---|
| `cpu` | miner (CPU), local validator, dashboard | Default. Uncomment `[dwave]` in `data/config.toml` for D-Wave. |
| `cuda` | miner (CUDA), local validator, dashboard | Requires NVIDIA GPU + Docker GPU runtime. |

Every node bundles its own substrate validator — there's no separate validator-only or miner-only profile.

The stack uses fixed container names (`quip-validator`, `quip-cpu`, `quip-dashboard`, …), the same ones a Quip Node Manager node uses, and publishes host ports `20049`, `30333`, `80` and `443` even in dev mode. Run one stack per host: stop any Node Manager node first. In dev mode (`QUIP_HOSTNAME=:20049`) the stack does not need ports 80 and 443, so if something else on the host holds them, drop them in a `docker-compose.override.yml` (`!override` needs Docker Compose 2.24.4 or later):

```yaml
services:
  dashboard:
    ports: !override
      - "20049:20049"
      - "127.0.0.1:${QUIP_LOG_PORT:-5514}:5514/udp"
```

```bash
# CPU miner + local validator (testnet)
docker compose --profile cpu up -d

# CUDA miner + local validator (testnet)
docker compose --profile cuda up -d
```

#### Initial sync

The first testnet start normally waits for the validator to sync. `up -d` waits
on the validator healthcheck while it is starting. The 24-hour start period is
finite: after enough later failures Docker marks the validator unhealthy, and
the optional `required: false` dependency can let the miner start anyway. Check
actual health and logs rather than treating a successful `up` as proof of a
completed sync. On a fresh install the sync can take a long time, because the
stack runs an archive node and replays every block from genesis. Later starts
reuse the database in `data/aglais-120-chain-db` and only import the blocks
produced while the node was stopped.

The miner needs current chain state, and the coordinator waits for the sync on
its own as well. Aglais's genesis runtime is spec 120, which exposes `QuantumPowApi` v3,
above the coordinator's minimum of v2, so the coordinator's runtime
check passes even against a node that is still catching up. Until the
validator stops syncing, the coordinator logs `validator is syncing at block …;
waiting before funding and mining`. The
`validator runtime quip/103 exposes QuantumPowApi v1` error came from the
retired testnet's genesis runtime and does not occur on Aglais. If the
coordinator does reject the runtime, query `state_getRuntimeVersion` at the
block being diagnosed and check sync progress before deciding whether an image
upgrade is needed.

The dashboard does not depend on the validator's healthcheck, so it starts
at once. Its indexer applies its own sync gate: while the validator is
still catching up, the indexer waits and does not index a partial chain.

Watch progress from a second terminal:

```bash
docker compose --profile cpu logs -f quip-validator
docker compose --profile cpu ps          # quip-validator: (health: starting) -> (healthy)
```

A syncing node reports its target block and its peer count:
`⚙️ Syncing 234.6 bps, target=#1353316 (4 peers)`.

A node that stays at block 0 with 0 peers may be on the wrong genesis, but DNS,
a firewall, bootnode reachability or another network failure can produce the
same symptom. Check connectivity, and check that `--chain` points at
`chain-specs/aglais-network.json`, whose genesis is `0xc714…0e54`, and that
`data/aglais-120-chain-db` does not hold a database from another chain. Pass the
file, not a preset name.

#### Local dev chain

Use a **dedicated disposable checkout and host** for local development, not your live operator checkout. `make localdev` is destructive: it stops both Compose projects, wipes `data/aglais-120-chain-db/chains` (including its chain keystore), and replaces `data/config.toml`. It retains and reuses other files under `data/`, including the miner keystore. Back up anything you need before using it.

```bash
# In the disposable checkout, with .env already configured:
make localdev
```

This uses `//Alice` as the sole dev authority, Foundation member and faucet authority; resolves image tags; starts the validator/dashboard/faucet; seeds the topology; then starts mining. The explicit `docker compose -p quip-localdev -f docker-compose.yml -f docker-compose.localdev.yml ...` form selects the dev project, but is **not an equivalent first-run shortcut**: it does not prepare the miner config, clear an incompatible database, or seed topology.

The override is opt-in and is not auto-loaded. Container names, certificate volumes and dashboard data are namespaced, but miner and validator bind mounts and host ports are still shared with the base stack. Namespacing does not make the stacks safe to run together from one checkout. The dev validator enables unsafe RPC and Caddy forwards `/rpc` on published interfaces: do not expose this disposable stack to an untrusted network. `QUIP_HOSTNAME=:20049` means HTTP-only, not loopback-only.

**Monitor your node at [http://localhost:20049/](http://localhost:20049/)** — or `https://<your-hostname>/` (and `:20049`) when running on a remote machine with TLS.

`cron.sh` detects running testnet containers (`quip-cpu` or `quip-cuda`, plus optional `quip-faucet`) and preserves those profiles. It deliberately ignores `-localdev` containers; run only one miner profile per stack.

### TLS

With the default `QUIP_HOSTNAME=:20049`, Caddy serves HTTP on port 20049 with no TLS — good for local dev with the `cpu` / `cuda` profiles. Access the dashboard at `http://localhost:20049/`.

For production, set `QUIP_HOSTNAME` to the comma-separated form (`example.com, example.com:20049`) and `CERT_EMAIL` to a valid address. Caddy provisions a Let's Encrypt cert via HTTP-01 on `:80`, serves HTTPS on `:443` and `:20049`, and redirects HTTP to HTTPS. Port 80 must be reachable from the internet during provisioning and every renewal — if it isn't (firewalled host, port already taken, NAT without port-forward), see the [DNS-01 alternative](#4-decide-on-the-acme-challenge-type) in the upgrade flow.

The default ACME issuer is **Let's Encrypt**, with **ZeroSSL** as an automatic fallback (built-in to Caddy 2.6+). To pin ZeroSSL as the primary issuer — useful if you want longer cert validity or have hit LE rate limits — mount a Caddyfile that sets `cert_issuer zerossl` over `/etc/caddy/Caddyfile` in `docker-compose.override.yml`. Start from `deploy/Caddyfile` in the dashboard repository, and optionally set `ZEROSSL_API_KEY` in `.env` for pre-provisioned EAB credentials.

Certs persist in the `quip-caddy-data` named volume across container recreations.

### Dashboard

The dashboard polls the local validator (`ws://quip-validator:9944`) and the local miner (`http://quip-miner:8086`) over the compose network. The node's RPC is **not** exposed to the host directly. All external traffic goes through Caddy in the dashboard container.

To index a remote validator, set `QUIP_VALIDATOR_RPC_URLS` in `.env`. This changes only the dashboard; it neither removes the bundled validator nor changes the miner’s `[miner].validators`. A genuinely miner-only deployment needs a separately reviewed Compose override. The value is comma-separated; the indexer rotates through the list on failure:

```bash
QUIP_VALIDATOR_RPC_URLS=wss://bootnode-1.aglais.quip.network:20049/rpc,wss://bootnode-2.aglais.quip.network:20049/rpc,wss://bootnode-3.aglais.quip.network:20049/rpc
```

The index persists in `dashboard-data-120/dashboard.db`, so it survives container recreations. While the validator is still syncing, the indexer waits and does not index a partial chain.

### Validator setup

Every `cpu` or `cuda` profile runs a local node with `--validator`. That alone does not make it one of the chain's active validators: since runtime 120 that takes owner-bound session keys, a bond and Foundation approval (see below). Mining registration is separate. What changes by deployment:

- **Inbound `:20049`** (Caddy) — required for the dashboard/RPC surface to be reachable from the public internet.
- **Inbound `:30333/tcp+udp`** (libp2p) — same priority as `:20049`. Lets other validators dial yours so you're a participating peer instead of a leaf. Mining works without it (outbound to bootnodes is enough), but your peer count stays in the single digits.
- **TLS for the public RPC** is best-effort and Caddy-driven. Set `QUIP_HOSTNAME` to your real DNS name + `CERT_EMAIL`, open port 80 (HTTP-01) or wire DNS-01, and Caddy serves `wss://<host>/rpc` and `wss://<host>:20049/rpc`. Without those, the validator still runs locally and is reachable on the compose network (`ws://quip-validator:9944`) — only the public WSS endpoint is gated on the cert.
- **Docker Compose v2.20+** for the `depends_on.required: false` flag used to make the validator a soft dependency of the miner. On older versions, remove that line from `docker-compose.yml` (miner will retry RPC connection on startup either way).

After bringing the stack up, verify `:20049` and `:30333` are reachable from the public internet via [`check.quip.network`](https://gitlab.com/quip.network/check.quip.network) — see the [architecture section](#architecture) for the exact curl invocations.

The validator boots against `chain-specs/aglais-network.json` by default (see [Aglais](#aglais-the-quip-test-network) below). For a self-contained dev chain, use `make localdev` (see [Local dev chain](#local-dev-chain)).

Start the normal stack with `docker compose --profile cpu up -d` (or `cuda`). Ordinary miner operators do not need session keys.

Joining the validator set is a separate, approved step since runtime 120. Follow the developers.quip.network guide [Run A Validator (TestNet)](https://developers.quip.network/docs/nodes/run-a-validator-testnet). In short: generate session keys bound to your stash with `author_rotateKeysWithOwner`, which returns the keys and an ownership proof; bond AGLS, register the keys with `session.set_keys(keys, proof)` and declare that you validate (the portal's **Bond & Validate** sends these together); then wait for the Quip Foundation to approve the stash and for the next validator election. Keys from plain `author_rotateKeys` carry no ownership proof and cannot be registered.

This stack runs the validator with `--unsafe-rpc-external --rpc-methods=safe`, so it refuses `author_rotateKeysWithOwner`, even from the same host. On a Linux host, use the guide's [Session keys on the Run A Node stack](https://developers.quip.network/docs/nodes/run-a-validator-testnet#session-keys-on-the-run-a-node-stack) recipe instead: it starts a short-lived second node on 127.0.0.1 that writes the keys into this validator's keystore. **Do not switch a publicly proxied validator to unsafe RPC to get around the refusal.** Authorized bootnode operators insert their genesis authority keys with the [bootnode key-insertion runbook](docs/testnet-deployment.md#session-keys-babe--grandpa) instead.

Notes:
- Running **two validators on one host** is not supported — the upstream litep2p transport's wildcard binding causes a port collision when multiple validators share a docker bridge. Use separate hosts or separate docker networks.
- **The validator database grows without bound, and that's the supported configuration.** It runs with `--state-pruning=archive --blocks-pruning=archive`, keeping every state trie and block body from genesis. Size the disk for that. You can reclaim disk by overriding both flags in a `docker-compose.override.yml`, but pruning breaks the dashboard: its descriptor worker scans from genesis and fails with `State already discarded` once it reads past the pruning window. A pruned node isn't a recommended configuration and likely reduces your point awards on the SNAG platform. Only prune if you accept losing the dashboard.
- The validator's libp2p node key is auto-generated at first start (under `data/aglais-120-chain-db/chains/<id>/network/secret_ed25519`). To pin a stable peer id across recreations, generate the key explicitly with `key generate-node-key --file /data/node-key` and add `--node-key-file=/data/node-key` to the validator command. Canonical bootnode operator setup is documented in [`docs/testnet-deployment.md`](docs/testnet-deployment.md).

### Aglais (the Quip test network)

The compose stack joins **Aglais** by default. Aglais is the Quip test network, in the way Sepolia is the Ethereum test network. Identity:

| Field | Value |
|---|---|
| Chain name | `AGLS (Quip Testnet)` |
| Chain id | `quip_testnet` |
| Chain type | `Live` |
| Genesis | `0xc7145a3f75f272fd19d27cf4466567f6fd893b87098d6b604078d467590b0e54` |
| Runtime | spec `121` at the time of writing, transaction version `7` (read the current value with `state_getRuntimeVersion`) |
| Token | `AGLS` (12 decimals, ss58Format=42) |
| Protocol id | `agls-network` |
| Bootnodes (embedded in spec) | `/dns4/bootnode-{1,2,3}.aglais.quip.network/tcp/30333/p2p/12D3KooW…` |
| Faucet | `https://faucet.aglais.quip.network` |
| Public RPC | `wss://bootnode-{1,2,3}.aglais.quip.network:20049/rpc` |

#### Joining

A fresh `docker compose --profile cpu up -d` boots straight onto Aglais. The spec is committed at `chain-specs/aglais-network.json` with the bootnode addresses embedded, and both image channels run Aglais. No extra bootnode configuration is needed unless you override for a private network.

#### Verifying the spec

The spec ships with a SHA-256 checksum:

```bash
(cd chain-specs && shasum -a 256 -c aglais-network.json.sha256)
# aglais-network.json: OK
```

The spec is built from the `v0.5.0-rc2` release of `quip-validator`: the `runtime-testnet` Wasm (600-slot epochs) with the `quip_testnet` genesis preset, whose council and validators are the three bootnode operators. The chain name, id, protocol id, bootnodes and properties are the previous Aglais spec's.

The validator image does not embed `runtime-testnet`, and from `v0.5.0` its built-in `quip-testnet` alias loads the retired spec-119 file. So `export-chain-spec --chain quip-testnet` does not reproduce this spec, and a node must not be started with `--chain quip-testnet`. Compose always passes this file.

To check it, boot it offline and read the genesis:

```bash
docker run --rm --network none --platform linux/amd64 -v "$PWD/chain-specs:/spec:ro" \
  registry.gitlab.com/quip.network/quip-validator/quip-network-node:v0.5.0-rc2 \
  --chain=/spec/aglais-network.json --tmp --rpc-port 9944 --rpc-external &
# then: chain_getBlockHash(0) == 0xc7145a3f75f272fd19d27cf4466567f6fd893b87098d6b604078d467590b0e54
```

Do not hand-edit `chain-specs/aglais-network.json`.

To check that a running node is on the same chain as the live network, compare the genesis hash it reports with the Aglais genesis above:

```bash
curl -s -X POST http://localhost:20049/rpc -H 'content-type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"chain_getBlockHash","params":[0]}'
# {"jsonrpc":"2.0","id":1,"result":"0xc7145a3f75f272fd19d27cf4466567f6fd893b87098d6b604078d467590b0e54"}
```

Use `https://<your-hostname>/rpc` on a TLS node. The validator also logs `Initializing Genesis block/state (… header-hash: 0xc714…0e54)` on its first start. The offline boot above checks the committed file; the genesis check confirms which chain a running node has joined.

Keep the committed spec across ordinary image and runtime upgrades: a runtime upgrade happens on chain and leaves the genesis unchanged. If the checksum fails, find out what changed the file and restore it from git; do not regenerate the checksum to accept unknown bytes. A new genesis is a coordinated network relaunch, such as the [spec-120 relaunch](#aglais-relaunch-spec-120), and comes with a new spec and new validator and dashboard data directories.

#### Authorities

Genesis authorities, Foundation members and the faucet authority are committed in [`quip-validator/runtime/src/genesis_config_presets.rs`](https://gitlab.com/quip.network/quip-validator/-/blob/main/runtime/src/genesis_config_presets.rs), and operator keys are derived with [`quip-validator/scripts/derive-operator-keys.sh`](https://gitlab.com/quip.network/quip-validator/-/blob/main/scripts/derive-operator-keys.sh). The bootnode key-insertion steps are in [docs/testnet-deployment.md](docs/testnet-deployment.md#session-keys-babe--grandpa).

#### Seeding the mining topology

A chain accepts no proof until Root registers a topology and makes it the default. Runtime 120 has no Sudo: Root is a 2-of-3 council motion around `ValidatorAdmission.dispatch_as_root`, so two of the three bootnode operators sign it. Operators never run it.

Aglais mines the dimer1200 family topology: `quip/twisted-ice-dimer` revision 1, solver-core recipe `x-w62-p1200`, on the live Advantage2 graph `zephyr-z12t4-live` (4575 nodes, 41474 edges). Its topology hash is `0x909cfee75bab5cb9de3ee73b763f3b974720da51a2db3b5073d94e0d85526971`.

The motion carries one `utility.batch_all` with the five calls `quip-coordinator seed-chain` (v0.3.8-rc9) builds: register the topology, set the difficulty (`min_solutions` 1, start energy `-4900000` milli, diversity 0), set the energy band (`-5100000` to `-4800000`), add it to the mineable set, and make it the default. `seed-chain` itself proposes with threshold 1, which only passes on a one-member council such as `--chain=dev`.

Verify afterwards that `QuantumPow.DefaultTopology` reads back `0x909c…6971`. A miner against an unseeded chain logs `feeder: chain has no mining snapshot (no registered/mineable topology); staging nothing` and stages no work.

#### Local development and private networks

For a self-contained dev chain, use `make localdev`. It runs the validator on the image's built-in `--chain=dev` preset, so its dev genesis comes from the selected image (see [Local dev chain](#local-dev-chain)).

To join a private network with its own spec, point `QUIP_CHAIN_SPEC` in `.env` at that file. To add bootnodes, append `--bootnodes=<multiaddr>` entries to the validator `command:` via a `docker-compose.override.yml` (compose cannot split one env var into multiple argv tokens, so there is no env knob for this).

### Faucet

The `faucet` profile adds a small HTTP service. Its `/request` endpoint sends `Balances.transfer_keep_alive` from a dedicated base wallet. The funder tops that base wallet up with a signed `FaucetOps.mint`, which the runtime accepts only from the `FaucetOps.Authority` account while the faucet is enabled: the faucet reads both at startup and exits if the funder is not that account or the faucet is not enabled. The bundled configuration is intended for a dev chain, whose genesis makes the default funder, `//Alice`, the faucet authority and enables the faucet. The funder can be a URI such as `//Alice`, a raw seed or a mnemonic; see the [faucet documentation](https://gitlab.com/quip.network/faucet) before any other deployment. A faucet-only stack (`--profile faucet` with no `cpu` or `cuda` profile) also brings up the dashboard container, which binds ports `80`, `443`, and `20049`.

```bash
# Start the dev-funded faucet as part of the disposable localdev stack:
make localdev
```

HTTP API (through Caddy):

```bash
# Request funds for an address
curl -fsSL -H 'Content-Type: application/json' \
     -d '{"dest":"<ss58-or-0x-hex>","amount":1000000000000000}' \
     https://<your-hostname>/api/faucet/request

# Health check
curl -fsSL https://<your-hostname>/api/faucet/health
```

- `amount` is in plancks (smallest balance unit). Default 1000 UNIT on 12-decimal chains. Optional in the request body.
- Per-destination rate limit defaults to 60s (configurable via `QUIP_FAUCET_RATE_LIMIT_SECONDS`).
- The bot refuses to bind against a non-dev chain unless `QUIP_FAUCET_ALLOW_ANY_CHAIN=1`. Override only when the funder URI is legitimately allocated on the production chain.

### 6. Auto-updates (recommended)

On Linux with Bash 4+ and cron, install an hourly job that checks for new images and recreates containers only when digests change:

```bash
./cron.sh --install    # install the hourly cron job
./cron.sh --uninstall  # remove it
./cron.sh              # run a one-off update check
```

`pull_policy: always` on every image ensures the registry is checked each time. If an image hasn't changed, `up -d` is a no-op — no restart, no downtime. Logs are written to `data/update.log`.

The cron entry appends to `data/update.log`, so the user who installs it must be able to write there. If cron cannot open the file, the update check does not run; depending on its configuration, cron may mail the error to the local mailbox. The miner re-owns `data/` to uid 1000 on every start (see [step 3](#3-configure-credentials)), so on a host where your uid is not 1000, install the job as a user who can always write there and can run `docker compose` for this stack, such as root on a Linux host (`sudo ./cron.sh --install`).

## Updating Configuration

After editing `data/config.toml`, restart the node to pick up changes:

```bash
docker compose restart cpu   # or cuda
```

The config file is bind-mounted, so restarting re-reads it from disk. Use `--force-recreate` only if you change `.env` or `docker-compose.yml` (environment variables are baked into the container at creation time):

```bash
docker compose --profile cpu up -d --force-recreate
```

## Logs

Every service except the collector writes to one merged file, `data/logs/quip-node.log`. Each line carries the container name, so one `tail` shows the whole stack:

    make logs

This tails the merged file with a 200-line window. If the file does not exist yet (first boot), it falls back to `docker compose logs -f --tail=50` across the whole project. The collector is the exception — it stays on Docker's json-file driver so its own startup errors remain readable when the merged file is broken or missing. Read collector errors with `docker compose logs dashboard`. The collector output does not appear in the merged file.

The collector rotates the file at 10 MB and keeps 5 generations, the same as the v0.1 miner did. `docker compose logs` also still works, served from Docker's local cache rather than from the file.

**The merged file is best-effort, by design.** Every service reaches the collector over UDP so that a stalled or restarting collector never blocks a producer's startup (see `deploy/syslog-ng/syslog-ng.conf` in the dashboard repository). The tradeoff is dropped lines under a burst: a single container emitting a 20000-line burst can lose around 15 percent of them at the kernel's default receive buffer. `docker compose logs <service>` (or `make logs` equivalents per service) reads from Docker's own cache instead of the network and does not drop lines; treat the merged file as a convenience view and the per-service logs as the record of truth when every line matters. The collector raises its UDP receive buffer (`so-rcvbuf`) to narrow the loss window, but the kernel still caps it at `net.core.rmem_max`; raise that on the host if you need it higher, for example `sysctl -w net.core.rmem_max=8388608`.

**The merged file is operational, not an audit log.** Any local process on the host can send a UDP datagram to the collector's port and have it appear as a line in `data/logs/quip-node.log`, tagged with whatever program name it chooses. Do not rely on this file to prove what a service did or did not log.

A single log line over 16 KB (for example a substrate panic or a RocksDB error dump) arrives in the merged file as several separately timestamped records instead of one. This is a limit of Docker's log copier, not of syslog-ng, and cannot be changed from this side — recognize a multi-part stack trace by matching timestamps.

**Known limitation:** `make logs` always tails `data/logs/quip-node.log`, the testnet stack's merged file. The localdev stack writes its own merged log to `data/logs-localdev/quip-node.log`, so `make logs` never shows localdev's merged output — read it directly, or use `docker compose logs -f <service>` against the localdev project.

**If the dashboard container fails to start**, its fixed host port may already be in use — a leftover container, a host syslog daemon, or another stack. Check with `ss -lunp | grep 5514` and free the port, or set `QUIP_LOG_PORT` in `.env` to move the collector off 5514. No other service depends on the dashboard container, so this failure does not block the validator, miner, or faucet.

If you have v0.1 logs, move any existing `data/logs/quip-node.log*` files into `data/logs/archive-v0.1/` before first start. The rotation would otherwise interleave stale v0.1 miner output with new merged output. Use these commands:

```bash
mkdir -p data/logs/archive-v0.1
mv data/logs/quip-node.log* data/logs/archive-v0.1/ 2>/dev/null || true
```

Run this only before first start, or stop the stack first. Moving the live file out from under a running collector unlinks it while syslog-ng still holds it open; the supervisor detects this and restarts syslog-ng automatically within one `QUIP_LOG_CHECK_INTERVAL`, but you can avoid even that gap by stopping the stack first or running `docker restart quip-dashboard` immediately afterward.

## Maintenance

| Task | Command |
|------|---------|
| View merged stack log | `make logs` |
| View miner logs | `docker compose logs -f cpu` (or `cuda`) |
| View validator logs | `docker compose logs -f quip-validator` |
| View faucet logs | `docker compose logs -f quip-faucet` |
| View dashboard logs | `docker compose logs -f dashboard` |
| View Caddy / TLS logs | `docker compose logs -f dashboard` |
| View auto-update logs | `tail -f data/update.log` |
| Restart after config change | `docker compose restart cpu` |
| Restart after .env change | `docker compose --profile cpu up -d --force-recreate` |
| Force pull and redeploy | `docker compose pull cpu && docker compose up -d cpu` |
| Stop everything | `docker compose --profile cpu --profile faucet down` |

Changing `QUIP_LOG_MAX_BYTES` or `QUIP_LOG_KEEP` requires a container recreate, the same as changes to the cache size vars. Use `docker compose --profile cpu up -d --force-recreate` (or `cuda`).

## Files

| File | Purpose |
|------|---------|
| `docker-compose.yml` | Validator + miner + faucet + dashboard services |
| `config/config.example.toml` | Canonical v0.3 config example, documented key by key (reference only, not mounted) |
| `data/config.toml` | Active node configuration (copied or seeded from `config/quip-miner.toml`) |
| `data/config.cpu.toml` | Legacy CPU mode template in the old `[global]` schema; the v0.3 miner rejects it (no `[miner]` section) |
| `data/config.cuda.toml` | Legacy CUDA GPU mode template in the old `[global]` schema; the v0.3 miner rejects it (no `[miner]` section) |
| `chain-specs/aglais-network.json` | Aglais (Quip test network) chain spec (committed; mirrored from quip-validator). Keep it across ordinary image and runtime upgrades; its genesis changes only at a coordinated relaunch |
| `chain-specs/aglais-network.json.sha256` | SHA-256 checksum for the Aglais spec |
| `data/aglais-120-chain-db/` | Validator base path (keystore, db, libp2p key; gitignored) |
| `docs/testnet-deployment.md` | Operator host setup for canonical testnet bootnode validators |
| `scripts/sysctl-tune.sh` | Host kernel tuning (BBR + fq + no slow-start-after-idle) |
| `scripts/validator-healthcheck.sh` | Validator sync gate, mounted into the validator container as its healthcheck |
| `.env` | Compose interpolation source: QUIP_HOSTNAME, CERT_EMAIL, DWAVE_API_TOKEN, DWAVE_API_SOLVER, tags + knobs (not checked in) |
| `env.example` | Template for `.env` |
| `config/quip-miner.toml` | Miner first-run config template (Aglais faucet_url), mounted over the image's `/app/config.toml` |
| `config/advantage2-system1-h0.spec.json` | Topology spec the network mines against (`0xcbec…70e7`). Input to `seed-chain`, not read at runtime |
| `config/localdev.{cpu,cuda}.toml` | Localdev miner configs; `make localdev` copies the profile's variant to `data/config.toml` |
| `dashboard-data-120/` | Dashboard index database (`dashboard.db`), `/files` data, and collector state (bind mount, gitignored) |
| `quip-caddy-data` | Docker named volume for Caddy's certs + state, mounted into the dashboard container |
| `quip-caddy-config` | Docker named volume for Caddy's autosaved config, mounted into the dashboard container |
