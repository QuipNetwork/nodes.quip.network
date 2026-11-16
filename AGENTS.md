# AGENTS.md — `nodes.quip.network`

Infrastructure-as-code for Quip Network operator nodes. Docker Compose deployment that bundles a substrate validator, a quantum-PoW miner, and the dashboard image, which runs the dashboard, Caddy reverse proxy with auto-TLS, the merged-log collector, and an embedded Turso index.

If you're an AI agent working on this repo, read this file first. It's the cross-tool standard ([read by Claude Code, Codex, Cursor, etc.](https://agents.md)). The [README.md](README.md) is the operator-facing equivalent; this file is the agent-facing version with extra context.

## Purpose

- Make it trivial for an operator to join Aglais, the Quip test network (`make testnet`), or spin up a self-contained dev chain (`make localdev`).
- Compose all the moving pieces (validator, miner, dashboard) into a single `--profile cpu up -d` flow with no manual chain-state seeding.
- Provide a backed-up v0.1/v0.2 config migration toward v0.3 (`make updateconfig`). Operators must review public address, backend and funding settings before restart; conversion alone does not guarantee a runnable configuration.

## Invariants (do not violate)

- **Do not generate or replace authority operator keys.** Authority mnemonics and libp2p identities are provisioned through the upstream validator procedure. Distinguish those keys from ordinary miner keygen: the v0.3 miner entrypoint creates `data/keystore.json` only when absent. Preserve existing keys and never expose mnemonic text.
- **No secrets in git.** `data/` content (keystores, mnemonics, node keys, signing.json) is gitignored. The `tests/fixtures/v0.1/qpu/data/config.toml` D-Wave token is `DEV-FIXTURE-FAKE-TOKEN-DO-NOT-USE` — never use a real token in fixtures.
- **Do not tag v0.2.0** in `quip-validator` from this session. That's a coordinated release step.
- **No direct pushes to `main`.** Use a feature branch and a reviewed MR. The old `v0.2` integration workflow is historical, not the default branch for new work.
- **No `Co-Authored-By: Claude` trailers.** This repo follows the global CLAUDE.md commit standard — no LLM attribution in commits.
- **Use `trash` instead of `rm -rf`** (hook-enforced for `rm -rf`). Falls back to `rm -rf` on hosts without `trash` installed (CI/Linux servers); the macOS workflow expects `trash` for recoverable deletes.
- **Prefer dedicated tools over Bash.** `Read`/`Edit`/`Write` over `cat`/`sed`/`echo`.

## Repo layout

| Path | Purpose |
|---|---|
| `docker-compose.yml` | Canonical stack — Aglais (the Quip test network) by default. Validator bundled into `cpu`/`cuda` profiles. |
| `docker-compose.localdev.yml` | **Opt-in, disposable deployments only.** Uses `-p quip-localdev`, dev authority/faucet and namespaced containers/dashboard state. Miner and validator `data/` bind mounts and host ports remain shared with the base stack. `make localdev` stops both projects, wipes chain state/keys and replaces miner config. Namespacing does not make it coexist safely with testnet. |
| Dashboard image | Runs Caddy (routes `/rpc` → `quip-validator:9944`, `/api/faucet/*` → `quip-faucet:8087`, `/api/v1/*` → `quip-miner:8086`, `/files/*` and `/` → dashboard), syslog-ng on 5514/udp, and the Turso index. Its Caddyfile is `deploy/Caddyfile` in dashboard.quip.network. |
| `config/quip-miner.toml` | Mounted first-run v0.3 miner template. Stack-specific defaults include Aglais faucet and REST port 8086. Configure the advertised host/port before startup. Keep the mount until all defaults match a reviewed upstream template. |
| `config/localdev.{cpu,cuda}.toml` | Localdev miner configs (colocated dev faucet). `make localdev` copies the profile's variant to `data/config.toml` before bringing the stack up. |
| `chain-specs/aglais-network.json` | Aglais chain spec. Built from `quip-validator` `v0.5.0-rc2`: the `runtime-testnet` Wasm with the `quip_testnet` preset (see README) (the upstream preset name is unchanged). Keep it across ordinary image and runtime upgrades; it changes only at a coordinated relaunch from a new genesis (see Chain spec drift). |
| `chain-specs/aglais-network.json.sha256` | SHA-256 checksum sidecar — always update alongside the spec. |
| `data/config.toml` | Gitignored operator configuration, seeded from `config/quip-miner.toml` on first start. |
| `data/config.cpu.toml`, `data/config.cuda.toml` | Legacy v0.1 `[global]` examples, not valid v0.3 startup configs. New operators copy `config/quip-miner.toml`; enable the desired backend there. |
| `scripts/upgrade-config.py` | Stdlib-only Python 3.11+ v0.1/v0.2→v0.3 converter. Native mode can access the sibling `.env`; the Docker wrapper mounts only `data/`. See README for schema-specific migration and funding-opt-out ordering. |
| `scripts/newest-tags.py` | Resolves the newest published tag per quip image from the GitLab registry, newest by publish time. Two anonymous GraphQL requests, stdlib-only Python 3.11+. Takes the output path as its argument, so `make localdev` calls it as `newest-tags.py data/localdev.tags.env` rather than redirecting — the script reads the previous run's tags and reuses them when the registry does not answer. Echoes back any `QUIP_*_TAG` already pinned in `.env` or the environment. |
| `scripts/wait-qblock.py` | `make localdev-check`, the last step of `make localdev`. Polls `QuantumPow.QBlockCount` through Caddy's `/rpc` and fails unless the dev chain mines a qblock within `QBLOCK_TIMEOUT` seconds (default 600). One qblock proves seeding, faucet funding, miner registration and a family proof all worked. Stdlib-only Python 3.11+. |
| `scripts/sysctl-tune.sh` | Host kernel tuning (BBR + fq + no slow-start-after-idle). |
| `scripts/validator-healthcheck.sh` | The validator's docker healthcheck, bind-mounted to `/usr/local/bin/validator-healthcheck`. Reads `system_health` over bash's `/dev/tcp`, because the node image ships no HTTP client. Exits 0 when the node is not major-syncing and either has peers or runs a chain that expects none. The miner and the faucet gate on it with `condition: service_healthy`. |
| `tests/fixtures/v0.1/{cpu,cuda,qpu,already-v0.2}/data/config.toml` | Trimmed real operator configs used by the converter test suite. |
| `tests/test_upgrade_config.py` | Converter regression suite; collect with pytest for the current case count. |
| `cron.sh` | Auto-update sidecar (hourly cron) — detects running profiles from container names, pulls + recreates only on digest change. |
| `Makefile` | Operator entry points: `make testnet`, `make localdev`, `make updateconfig`, etc. |
| `env.example` | Template for `.env`. Read alongside `docker-compose.yml` to see all defaults. |
| `CHANGELOG.md` | Operator-facing release history. Historical descriptions are not current deployment instructions. |
| `docs/testnet-deployment.md` | Bootnode operator runbook (libp2p key, BABE/GRANDPA session keys, ports). |

## Working conventions

### Modifying compose

After editing `docker-compose.yml` or `docker-compose.localdev.yml`, always validate both modes parse:

```bash
docker compose config --profiles
docker compose -f docker-compose.yml -f docker-compose.localdev.yml --profile cpu config --services
```

Profile membership changes (services moving between `cpu`/`cuda`/`faucet`) need to be cross-checked against `cron.sh` `detect_profile()` — the auto-update logic infers profiles from running container names (`^quip-cpu$`/`^quip-cuda$`/`^quip-faucet$`). That matches the **testnet** names only: localdev's `-localdev`-suffixed containers are intentionally excluded, so the hourly cron never recreates a dev stack as testnet.

When adding a service to the base file, also add a `-localdev` `container_name` override (and any named volume) to `docker-compose.localdev.yml` — otherwise the new service reuses the fixed global name and creates a name collision. This does not solve the remaining shared-data and host-port conflicts. Validate every service is namespaced:

```bash
docker compose -p quip-localdev -f docker-compose.yml -f docker-compose.localdev.yml --profile cpu config \
  | awk '/^services:/{s=1} /^volumes:/{s=0} s && /container_name:/{print}'
```

Every line should end in `-localdev`.

### Adding a Make target

Prefer thin wrappers over `docker compose` invocations. `PROFILE` is parameterized (`?= cpu`). Use `COMPOSE` for testnet (plain `docker compose`) or `COMPOSE_LOCALDEV` for localdev (`docker compose -p quip-localdev -f docker-compose.yml -f docker-compose.localdev.yml` — the distinct project name isolates Compose project membership, not host data or ports). Don't auto-load any `docker-compose.override.yml` — the rename was deliberate, see migration notes.

Because testnet (default project) and localdev (`-p quip-localdev`) are now separate projects, any teardown target must hit **both** — `make down` runs `docker compose down` once per project. `PROFILE=cuda` testnet boots also depend on `require-mps` (see the GPU/MPS note below); it's a no-op for `PROFILE=cpu`.

### GPU mining / NVIDIA MPS

The `cuda` service is wired for [NVIDIA MPS](https://docs.nvidia.com/deploy/mps/) (hardware SM sharing): `ipc: host`, `pid: host`, a `/tmp/nvidia-mps` bind-mount, and `CUDA_MPS_PIPE_DIRECTORY` + `CUDA_MPS_ACTIVE_THREAD_PERCENTAGE` (driven by `QUIP_GPU_UTILIZATION`, default 100). **MPS is a host facility** — the control daemon runs on the host, not in any container, so the image alone cannot enable it; the `MPS not active in container` miner log is correct graceful degradation, not an image bug. MPS is unsupported under WSL2 / Docker Desktop.

`make testnet PROFILE=cuda` runs the `require-mps` target first, which idempotently starts `nvidia-cuda-mps-control -d` on the host (pipe dir `/tmp/nvidia-mps`, matching the compose bind-mount). Best-effort: a missing binary or a failed start (needs root, or unsupported host) only warns — the miner still boots, degraded. `require-mps` is a no-op for `PROFILE=cpu`. The compose settings are inert (not harmful) on hosts without a running daemon, so `cron.sh`'s plain `docker compose up -d` recreate path is safe — it rejoins the already-running host daemon without restarting it.

### Editing the converter

`scripts/upgrade-config.py` is stdlib-only on purpose — runs without `pip install` on any Python 3.11+ host, plus inside `python:3.12-alpine` (the docker fallback). When you add behavior, also add a pytest case in `tests/test_upgrade_config.py` using the existing `_copy_fixture` pattern, and run the full suite (`python3 -m pytest tests/test_upgrade_config.py -q`).

### Chain spec drift

`chain-specs/aglais-network.json` is built from `quip-validator` `v0.5.0-rc2`: the `runtime-testnet` Wasm with the `quip_testnet` preset. Aglais is the Quip test network (like Sepolia for Ethereum). Its genesis is `0xc714…0e54` (runtime spec 120). The image's built-in `quip-testnet` alias still loads the retired spec-119 file, so never re-export it from the image; always boot from this file.

Keep the committed spec across ordinary image and runtime upgrades: a runtime upgrade happens on chain and leaves the genesis unchanged. A checksum failure (`(cd chain-specs && shasum -a 256 -c aglais-network.json.sha256)`) calls for finding out what changed the file and restoring it from git, not for regenerating the spec or its sidecar. A new spec comes only with a coordinated relaunch from a new genesis, such as the spec-120 relaunch, which also moved the validator and dashboard data directories. Check a running node's chain with `chain_getBlockHash(0)`.

The validator base path is `data/aglais-120-chain-db`, one directory per genesis. Because the chain id never changes, an older base path (`data/aglais-chain-db`, `data/validator-data`) holds a `chains/quip_testnet` database from a retired genesis. Mounting it would fail on genesis mismatch. The dashboard's `dashboard-data-120` is per genesis for the same reason: its index binds to the first genesis it sees.

A stale chain spec presents as: validator's libp2p connects fine, but `system_health.peers=0` because the substream-level handshake rejects on genesis-hash mismatch. Real symptom is silent — debug logs (`-l sub-libp2p=debug,litep2p=debug`) show `failed to negotiate substream ... block-announces`.

### Verifying ports

`check.quip.network/checkport?port=N` self-checks the caller's public IP. Use it (not a third-party port checker) so the operator host's source IP is what gets tested. Documented in README architecture section.

### Commits

- Imperative mood, ≤72 char subject.
- Body explains *why*, references the symptom or operator feedback that motivated the change.
- One logical change per commit. Multi-file changes are fine if they form one coherent shape (e.g., docker-compose.yml + Makefile + README all reflecting a profile rename).
- Push the reviewed feature branch only with owner authorization — never directly to `main`.

## Operator workflows

```
make testnet     →  (PROFILE=cuda: start host MPS daemon) docker compose --profile cpu up -d   (live testnet)
make localdev    →  stop BOTH projects + wipe shared chain/keys + replace config + start/seed dev stack (disposable checkout/host only)
make updateconfig → python3 scripts/upgrade-config.py data                          (v0.1/v0.2 → v0.3; review required)
make down        →  tear down BOTH projects (testnet default + quip-localdev)
make clean       →  down + wipe chain + drop aglais-pgdata + quip-localdev-pgdata volumes + wipe dashboard-data-120 + dashboard-data-localdev   (destructive)
```

The flow on a clean `make testnet` boot:

1. `quip-validator` starts → joins Aglais via the three bootnodes embedded in `chain-specs/aglais-network.json`.
2. `cpu` (or `cuda`) miner starts → self-bootstraps on startup: funds its account via `https://faucet.aglais.quip.network` and registers it in `QuantumPow.Miners` (retrying until the validator has synced), then mines against the chain’s currently mineable topology. Do not infer the live topology hash from a preset name.
3. `dashboard` comes up alongside.

---

# v0.1 → v0.2 Migration Reference

**Historical migration reference, with current v0.3 caveats below.** Follow the current README and templates for deployment.

This records what changed between the v0.1 P2P-mesh node and the v0.2 substrate-validator + RPC-client miner architecture. Operator-facing version of much of this is in [CHANGELOG.md](CHANGELOG.md); this version emphasizes the *why* so future agents understand the constraints.

## The big shift

v0.1 was a P2P mesh of `quip-node` processes. Each node owned its own libp2p stack, served its own TLS-terminated REST + WebSocket surface, and propagated work via QUIC peer connections. Mining proofs flowed peer-to-peer in a gossip overlay.

v0.2 replaces the P2P mesh with a **Substrate-based chain** (`quip-validator`). Each operator now runs:
- a **substrate validator** (`quip-network-node`) that participates in consensus via libp2p `:30333` and serves substrate RPC at `:9944` (Caddy-fronted at `/rpc`)
- a **miner** (`quip-miner`) that's a *client* of the validator: pure outbound WebSocket RPC, no inbound listeners
- the **dashboard** (with embedded Caddy), same as v0.1 but reconfigured

Every key that was "miner-as-peer" (P2P, TLS at the miner, gossip, TOFU pinning) lost its consumer. Every key that's "miner-as-RPC-client" (validator URLs, hybrid keystore, faucet auto-fund) is new.

## Binary + image renames

| v0.1 | v0.2 | Notes |
|---|---|---|
| `quip-node` | `quip-miner` | Binary inside the miner image. |
| `quip-network-node-cpu` (image) | `quip-miner-cpu` | Same trick for CUDA. |
| `docker/quip-node.cpu.toml` | `docker/quip-miner.cpu.toml` | Image-baked config template. |
| `systemd-linux/quip-node.systemd.toml` | `systemd-linux/quip-miner.systemd.toml` | Systemd unit. |
| _new_ | `quip-network-node` | The substrate validator binary (from `quip-validator`). |

## Config schema (`data/config.toml`)

**Top-level rename**: `[global]` → `[miner]`. The catch-all v0.1 section is now scoped to the miner's substrate connection (validator list, keystore, identification).

| v0.1 key | v0.2 destination | Notes |
|---|---|---|
| `[global]` (table) | `[miner]` | Rename. |
| `[global].node_name` | `[miner].node_name` | Most important field — carried over by the converter. |
| `[global].public_host`, `.public_port` | `[miner].public_host`, `.public_port` | Promoted to first-class (was commented in v0.1). |
| `[global].rest_host`, `.rest_port` | `[dashboard].listen` | v0.2 put these in `[miner]`. v0.3 removed both and serves the REST surface from `[dashboard]`. The value is pinned to `0.0.0.0:8086` because Caddy proxies `/api/v1/*` to `quip-miner:8086`. A v0.1 port such as 443, used when the miner served TLS itself, breaks the Caddy upstream, so the converter carries nothing over and warns. |
| `[global].log_level`, `.node_log` | `[miner].log_level` | `log_level` promoted. `node_log` carried over by converter but nothing reads it — the miner logs to stdout, and every service except the collector merges into `data/logs/quip-node.log`. |
| `[global].secret` | dropped | Deterministic-key seed replaced by hybrid keystore (current Aglais H4 uses sr25519 + FN-DSA-512) at `signer_key`. |
| `[global].genesis_config` | dropped | Genesis owned by validator (chain spec baked into binary). |
| `[global].auto_mine` | dropped | Miner mines unconditionally once connected. |
| `[global].peer = [...]` | dropped | No P2P mesh. Use `[miner].validators` for substrate RPC failover. |
| `[global].timeout`, `.heartbeat_*`, `.fanout` | dropped | QUIC peer timeouts, no consumer. |
| `[global].verify_tls`, `.ca_bundle`, `.tls_cert_file`, `.tls_key_file`, `.rest_tls_*`, `.tofu`, `.trust_db` | dropped | TLS termination moved to Caddy. |
| `[global].rest_insecure_port`, `.webroot` | dropped | Collapsed into single `rest_port`; Caddy handles ACME. |
| `[global].http_log` | dropped | HTTP logs go to stdout and reach the merged file through the syslog driver. |
| `[global].telemetry_enabled`, `.telemetry_dir` | dropped | File-based per-block telemetry replaced by `/api/v1/*` REST surface. |
| `[telemetry_api]` table | dropped | In-process bearer-token auth gone; access control is deployment-layer (reverse-proxy auth, network policy). |
| `[miner].validators` | **new, required** | Ordered failover list of substrate WS URLs. Default `["ws://quip-validator:9944", "ws://127.0.0.1:9944"]`, matching the coordinator's own built-in fallback. Writing only the first entry silently removes the loopback fallback. |
| `[miner].signer_key` | **new, required** | Path to the hybrid keystore (current Aglais H4 uses sr25519 + FN-DSA-512). Default `/data/keystore.json`; entrypoint auto-generates on first start. |
| `[miner].faucet_url` | **new, optional** | Dev auto-topup. Production: `https://faucet.aglais.quip.network` (converter default). Set empty to opt out. |
| `[cpu]`, `[gpu]`, `[cuda.N]`, `[nvidia.N]`, `[metal]`, `[modal]`, `[qpu]`, `[dwave]`, `[ibm]`, `[braket]`, `[pasqal]`, `[ionq]`, `[origin]` | **preserved verbatim** | Preservation is not validation. The v0.3 coordinator reads `[cpu]`, `[cuda.N]`, `[metal]` and `[dwave]`/`[qpu]`; move legacy GPU settings into supported tables. |

### v0.2 → v0.3

| Change | Detail |
|---|---|
| `[miner].rest_host`, `[miner].rest_port` | Obsolete; use `[dashboard].listen`. At quip-solver v0.3.8 they are ignored, not independently rejected. A no-backend diagnostic may mention them as a migration hint. |
| `[dashboard]` table | `listen` plus `data_dir`. `listen` must match the dashboard image's Caddyfile, which proxies `/api/v1/*` to `quip-miner:8086`. Upstream's own template says `20100`; this stack uses `8086` and `config/quip-miner.toml` patches it. |
| backend section | **required**. The coordinator refuses to start without one of `[cpu]`, `[cuda.N]`, `[metal]`, `[dwave]`/`[qpu]`. The converter warns instead of inventing one. |
| `binary` per backend | Selects the miner variant. The v0.3.8 image template lists `quip-cpu-sa`, `quip-cpu-gibbs` and `quip-cpu-sb` as production binaries; inspect the selected image for its available binaries. The converter writes `quip-cpu-sa` into a `[cpu]` table that has none. |
| `[miner].faucet_url` | Repointed at the Aglais faucet when it still names the retired testnet. |

`config/config.example.toml` is the canonical documented example of the v0.3 schema.

**Loader aliases (do NOT rely on)**: `[miner].listen` → `rest_host`, `[miner].port` → `rest_port`. The v0.2 loader silently rewrites these for copy-paste safety, but semantics flipped (v0.1 QUIC peer port → v0.2 telemetry REST). The converter drops `listen`/`port` with a loud warning instead of using the alias, to prevent an operator with `port = 20049` from accidentally exposing the REST API on what used to be the peer port.

## `.env` schema

| v0.1 var | v0.2 destination | Notes |
|---|---|---|
| `QUIP_NODE_URL` | `QUIP_VALIDATOR_RPC_URLS` | Plural, comma-separated. Drives chain indexing. The dashboard dials the miner REST surface directly through `QUIP_MINER_REST_URL`, not through this variable. |
| `QUIP_NODE_TOKEN` | dropped | Bearer-token access control is now deployment-layer. |
| `QUIP_HOSTNAME` | unchanged (semantics expanded) | Drives Caddy listen + TLS. Comma-separated form (`host, host:20049`) needed for prod TLS. |
| `QUIP_VALIDATORS`, `QUIP_FAUCET_URL`, `QUIP_REST_PORT`, `QUIP_REST_HOST`, `QUIP_SIGNER_KEY` | **dead** (config-driven) | The v0.2.1-rc miner images have no configuration env vars — set `[miner].validators` / `.faucet_url` / `.signer_key` and `[dashboard].listen` in `data/config.toml` instead. `make updateconfig` backfills these keys and strips the dead lines from `.env`. |
| `QUIP_VALIDATOR_TAG`, `QUIP_VALIDATOR_RPC_URLS`, `QUIP_FAUCET_TAG`, `QUIP_FAUCET_NODE_URL`, `QUIP_FAUCET_KEY`, `QUIP_FAUCET_RATE_LIMIT_SECONDS`, `QUIP_FAUCET_ALLOW_ANY_CHAIN`, `VALIDATOR_NAME`, `CERT_EMAIL`, `ZEROSSL_API_KEY`, `QUIP_MINER_CPUSET`, `QUIP_CHAIN_SPEC`, `QUIP_DASHBOARD_TAG`, `QUIP_MINER_REST_URL` | new | See `env.example` for inline docs. |

`.env` is compose's interpolation source only — there is no blanket `env_file:` anywhere in `docker-compose.yml`, so a variable reaches a container only when an `environment:` entry wires it through. `SUBSTRATE_BOOTNODES` was dropped entirely (compose can't split one env var into multiple `--bootnodes` argv tokens; use a `docker-compose.override.yml`).

On the native v0.1 path, the converter (`scripts/upgrade-config.py`) migrates `.env` alongside `data/config.toml`: backs up to `.env.v0.1_backup`, strips `QUIP_NODE_URL`/`QUIP_NODE_TOKEN` (commented or uncommented), appends a commented `QUIP_VALIDATOR_RPC_URLS` placeholder. The existing-`[miner]` backfill has a separate env cleanup path. The Docker wrapper cannot read or migrate `.env`; see README.

## Compose topology

| Aspect | v0.1 | v0.2 |
|---|---|---|
| Validator | n/a (no chain) | New service `quip-validator`; bundled into the `cpu` and `cuda` profiles by default. |
| Profiles | `cpu`, `cuda`, `qpu` (separate) | `cpu`, `cuda`, `faucet`. QPU collapsed into `cpu` profile + `[qpu]`/`[dwave]` config sections. `validator-cpu`/`validator-cuda` collapsed (briefly existed, removed when the validator became default-bundled). |
| Override file | `docker-compose.override.yml` (auto-loaded by `docker compose`) | `docker-compose.localdev.yml` (**opt-in**; not auto-loaded). Renamed deliberately so plain `docker compose --profile cpu up -d` boots testnet instead of silently flipping to `--chain=dev`. Operators who carry over a stale `docker-compose.override.yml` working-copy file will keep getting the dev chain until they remove it. |
| Faucet | not present | `quip-faucet` service in the `faucet` profile (testnet) or wired into `cpu`/`cuda` via the localdev override (dev). |
| Bootstrap | manual | The `cpu`/`cuda` miner self-bootstraps on startup: it auto-funds via `[miner].faucet_url` in `data/config.toml` and registers itself in `QuantumPow.Miners` (retrying until the validator has synced) before it begins mining. No separate bootstrap container. |
| Dashboard indexer | `QUIP_NODE_URL` (miner REST) | `QUIP_VALIDATOR_RPC_URLS` (substrate WS — drives chain indexing) and `QUIP_MINER_REST_URL` (dialed directly against the miner's REST port, not through Caddy). |

## Network / port layout

| Port | v0.1 | v0.2 |
|---|---|---|
| `30333/tcp+udp` | n/a | libp2p peer transport (substrate). Strongly recommended for inbound — your validator becomes a useful peer instead of a leaf. |
| `9944/tcp` | n/a | Substrate RPC (internal; Caddy proxies `/rpc` to it). Not host-published. |
| `9615/tcp` | n/a | Substrate Prometheus metrics (internal). |
| `20049/tcp` | host-published; quip-node REST | Caddy public API port. Same routes as `:443`. Required for operator deployments. |
| `80/tcp`, `443/tcp` | n/a | Caddy ACME HTTP-01 + HTTPS. Only needed if using HTTP-01 cert challenge (DNS-01 alternative is documented in README). |
| Miner REST | host-bound, miner-terminated TLS at `rest_port` (often 443) | internal `quip-miner:8086`; Caddy proxies `/api/v1/*` to it. Operators with `rest_port = 443` from v0.1 break the proxy until they (or the converter) sets it to 8086. |
| Validator-to-validator gossip | n/a (P2P mesh) | libp2p TCP + QUIC on `:30333`. Bootnodes hardcoded in chain spec. |

Verify any port from the public internet with `curl https://check.quip.network/checkport?port=N` — the service uses the caller's source IP, so run from the host you want to test.

## Chain spec

- v0.1 had no on-chain state. v0.2 introduces a committed chain spec (mirrored from `quip-validator`). Since the 2026-09-02 relaunch it is `chain-specs/aglais-network.json` for Aglais, the Quip test network; since the spec-120 relaunch it is built from the `quip-validator` `v0.5.0-rc2` `runtime-testnet` Wasm with the `quip_testnet` preset (see Chain spec drift).
- The genesis hash MUST match what bootnodes are serving. A mismatch can prevent peering even when transport connections succeed. Keep the committed spec across ordinary image and runtime upgrades; replace it only for a coordinated relaunch from a new genesis (see Chain spec drift).
- `chain-specs/aglais-network.json.sha256` is the checksum sidecar — replace both files together for a relaunch, and never regenerate the sidecar to accept a file that changed for an unknown reason.

## Topology + difficulty (on-chain state)

- You must set `QuantumPow.DefaultTopology` on chain before any miner can submit a proof. The v0.3 coordinator does not exit. It logs `feeder: chain has no mining snapshot (no registered/mineable topology); staging nothing`.
- `quip-coordinator seed-chain` is the operator tool for this on runtime 120 and later. It registers the dimer1200 family topology (`quip/twisted-ice-dimer` revision 1, solver-core recipe `x-w62-p1200`) on the embedded `zephyr-z12t4-live` graph, the 2026-09-21 hardware snapshot with 4,575 nodes and 41,474 edges. In the same Foundation motion it sets the difficulty (`min_solutions = 1`, `max_energy_milli = -4_850_000`, `min_diversity_milli = 0`) and the energy band (-5,100,000 to -4,800,000 milli), whitelists the topology, and makes it the default. Runtime 120 has no `Sudo`; the motion has threshold 1, so it executes at once only when the signer is the sole Foundation member, as `//Alice` is on `--chain=dev`. Pass `--sudo-key` with a dev URI, a BIP39 mnemonic, a 32-byte hex master seed, or a keystore path, or `--mnemonic-file` with a path to a BIP39 phrase. It refuses runtime 119.
- A family round sends the miner a salt lease, not an explicit problem: the solver session regenerates each instance from the descriptor and the nonce. From quip-solver-core 0.0.15 every SDK solver generates every registered family on its default session path, so stock SA binaries mine dimer1200. `quip-cpu-otsuka`, `quip-cuda-otsuka`, and `quip-metal-otsuka` run the Otsuka cluster kernel on it and reach much lower energies; the localdev configs select them.
- Runtime 120 has no `Sudo`: Root actions on Aglais go through a council motion (see the README's seeding section). The faucet's funder must be the account stored in `FaucetOps.Authority`: it signs `FaucetOps.mint` to top up the faucet's base wallet, which sends the user transfers. Read the authority from chain state.

## Faucet

- v0.1: not present.
- Aglais: `https://faucet.aglais.quip.network` (a separate Docker host running the `quip-faucet` image; its funder is the `FaucetOps.Authority` account, which was operator-1 at genesis and has changed since). Public; rate-limited per destination.
- v0.2 localdev: `quip-faucet` sidecar in the localdev override, running `//Alice` as the funder. Pre-funded at genesis.
- The miner auto-calls the faucet on first boot if `[miner].faucet_url` is set in `data/config.toml` — the miner self-bootstraps, no manual step (or separate bootstrap container) required.

## Operator workflow changes

| Workflow | v0.1 | v0.2 |
|---|---|---|
| First boot | edit `config.toml`, `docker compose up -d` | Convert if migrating, then review required public address, backend and funding settings before `make testnet`. |
| Funding the miner | manual transfer | Auto — the miner self-bootstraps via the configured `faucet_url`. |
| Registering the miner on chain | n/a | Auto — the miner self-registers in `QuantumPow.Miners` on startup. |
| Stopping the stack | `docker compose down` | `make down` (handles both profile sets). |
| Auto-update | hourly cron via `cron.sh` (detects profiles from container names) | Same — `cron.sh` rewrites itself in v0.2 to drop `validator-cpu`/`validator-cuda` branches and detect `cpu`/`cuda`/`faucet` independently. |
| Choosing dev vs testnet | dev was *implicit* via auto-loaded `docker-compose.override.yml` (foot-gun) | `make testnet` (default) vs `make localdev` (explicit `-f docker-compose.localdev.yml`). |

## Known footguns (current stack)

1. **Stale `docker-compose.override.yml` working-copy file.** `git pull` from the v0.2 rename commit (`d5c7ac3`) doesn't delete operator working-copy files. An untracked `docker-compose.override.yml` will still auto-load and override every `docker compose` call to the dev chain. Symptom: validator logs `📋 Chain specification: Development` instead of `Quip Testnet`. Fix: `rm docker-compose.override.yml` on the operator host.
2. **Obsolete REST keys.** v0.3 uses `[dashboard].listen = "0.0.0.0:8086"`. Old `[miner].rest_port` does not configure this listener. Caddy and `QUIP_MINER_REST_URL` must match.
3. **Chain spec drift.** Keep the committed Aglais spec across ordinary image and runtime updates. A different genesis is a coordinated network relaunch, not a routine image update: replace the spec only then, with new data directories as at the spec-120 relaunch, and check the new spec's genesis before adopting it.
4. **Seed the topology before miners join a fresh testnet.** No miner can submit a proof until Root seeds `DefaultTopology` with the batch `quip-coordinator seed-chain` builds; on runtime 120, Root is a council motion.
5. **Ownership.** Keep the bundled stack on 1000:1000. The miner entrypoint re-owns `data/`; host UID/GID values can conflict with the validator/dashboard. Do not recursively chown a running validator database.
6. **Backend selection is config-driven.** The v0.3 entrypoint starts `quip-coordinator --config /data/config.toml`, which supervises the selected backend binaries. Enable `[dwave]` (or the alternative `[qpu]`, not both), set its monthly `budget` and `budget_reset_day`, and supply `DWAVE_API_TOKEN` / `DWAVE_API_SOLVER` through `.env`. Credentials do not belong in TOML; anneal/read targets come from chain difficulty.
7. **NVIDIA MPS is host-side.** The `MPS not active in container` miner log means no host MPS daemon, not an image defect. `make testnet PROFILE=cuda` starts it (`require-mps`); raw `docker compose --profile cuda up -d` does not — start `nvidia-cuda-mps-control -d` (likely as root) yourself first, or accept the software-nonce fallback. Unsupported under WSL2 / Docker Desktop. See the GPU/MPS working-conventions note.
8. **Testnet and localdev are not state-isolated.** They have separate Compose projects/container names, but share miner/validator bind mounts and host ports. `make localdev` stops both projects, wipes shared chain state/keys and replaces the config. Use a disposable checkout/host and block untrusted access to dev unsafe RPC.

## See also

- [README.md](README.md) — operator-facing deployment guide.
- [CHANGELOG.md](CHANGELOG.md) — same v0.1 → v0.2 changes, framed as release notes.
- [docs/testnet-deployment.md](docs/testnet-deployment.md) — bootnode operator runbook.
- [`quip-validator/runtime/src/genesis_config_presets.rs`](https://gitlab.com/quip.network/quip-validator/-/blob/main/runtime/src/genesis_config_presets.rs) — upstream genesis authorities, Foundation members and faucet authority.
- [`quip-validator/scripts/derive-operator-keys.sh`](https://gitlab.com/quip.network/quip-validator/-/blob/main/scripts/derive-operator-keys.sh) — operator key derivation.
