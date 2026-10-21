# Operator workflow wrapper for nodes.quip.network.
#
# Two main entry points:
#   make testnet   -> join the live Quip Testnet
#   make localdev  -> self-contained single-validator dev chain
#
# Run `make help` for the full target list.

PROFILE          ?= cpu
SUDO_KEY         ?= //Alice
DATA             ?= data
# Seconds localdev-check waits for the first qblock.
QBLOCK_TIMEOUT   ?= 600
# Host pipe directory for the NVIDIA MPS control daemon (PROFILE=cuda only).
# Matches the path the cuda service bind-mounts in docker-compose.yml.
MPS_PIPE_DIR     := /tmp/nvidia-mps
# Plain `docker compose ...` defaults to live Quip Testnet — only
# docker-compose.yml is auto-loaded now that the localdev override was
# renamed off the magic `docker-compose.override.yml` filename.
COMPOSE          := docker compose
# Opt-in stack with the dev-chain override layered on top. Runs under its own
# `-p quip-localdev` project so its namespaced containers/volumes (see the
# container_name/volume overrides in docker-compose.localdev.yml) never collide
# with testnet by name. This does NOT isolate host ports or data/ bind mounts.
# make localdev stops both projects, wipes chain state and replaces miner config;
# use a dedicated disposable checkout/host, not a live operator checkout.
COMPOSE_LOCALDEV := docker compose -p quip-localdev -f docker-compose.yml -f docker-compose.localdev.yml
# Localdev resolves the newest published tag per image at run time. CI does not
# move `latest` for rc builds, so tracking it silently holds localdev on an old
# build. `make testnet` uses CHANNEL (beta by default), unless an explicit
# per-image tag overrides it. `make show-channel` prints those references.
TAGS_ENV         := data/localdev.tags.env
# --env-file replaces compose's default .env loading, so pass both: .env first
# for operator settings, the resolved tags second. A QUIP_*_TAG pinned in .env
# is echoed back unchanged by the resolver, so an explicit pin still wins.
COMPOSE_TAGGED   := $(COMPOSE_LOCALDEV) --env-file .env --env-file $(TAGS_ENV)

.DEFAULT_GOAL := help

.PHONY: help testnet localdev localdev-check pull down logs clean clean-chain require-env require-mps updateconfig updateconfig-docker show-channel

help:
	@echo "nodes.quip.network — operator targets"
	@echo ""
	@echo "  make testnet           Pull + bring up stack against live Quip Testnet"
	@echo "                         (PROFILE=cuda also starts the host NVIDIA MPS daemon)"
	@echo "  make localdev          Wipe chain, bring up self-contained dev stack"
	@echo "                         (validator on --chain=dev, faucet, seeded topology,"
	@echo "                          registered miner, dashboard)"
	@echo "                         DESTRUCTIVE: stops testnet, wipes chain keys/database,"
	@echo "                         replaces config. Use a disposable checkout/host."
	@echo "  make localdev-check    Wait for the dev chain's first qblock (fails after"
	@echo "                         QBLOCK_TIMEOUT=$(QBLOCK_TIMEOUT) s); localdev runs it last"
	@echo "  make updateconfig      Migrate v0.1/v0.2 config toward v0.3; review before boot."
	@echo "                         Backs up originals; reads the sibling .env if present."
	@echo "                         Override the dir with DATA=/path/to/data."
	@echo "  make updateconfig-docker  Python fallback; cannot read or migrate .env."
	@echo "                            Preserve custom validators/faucet in TOML (see README)."
	@echo "  make pull              Pull images for PROFILE"
	@echo "  make down              Tear down both profile sets"
	@echo "  make logs              Tail merged stack log (data/logs/quip-node.log)"
	@echo "  make clean-chain       Wipe data/aglais-120-chain-db/chains"
	@echo "  make clean             Full reset: down + wipe chain, old pgdata volumes,"
	@echo "                         dashboard-data-120, dashboard-data-localdev"
	@echo ""
	@echo "Variables (override on cmdline):"
	@echo "  PROFILE=$(PROFILE)         compose profile (cpu | cuda; faucet layers additively)"
	@echo "  SUDO_KEY=$(SUDO_KEY)       dev URI used for localdev seeding"
	@echo "  DATA=$(DATA)               data dir converted by updateconfig"

require-env:
	@test -f .env || { \
	    echo "error: .env not found. Create it with:"; \
	    echo "    cp env.example .env"; \
	    echo "    # Keep PUID/PGID unset (1000:1000) for the bundled stack."; \
	    exit 1; \
	}

# Ensure the host NVIDIA MPS control daemon is running before a GPU miner
# starts, so the cuda container's ipc:host + /tmp/nvidia-mps bind-mount actually
# enable hardware SM sharing instead of the software-nonce fallback. No-op
# unless PROFILE=cuda. Best-effort: a missing nvidia-cuda-mps-control, an
# unsupported host (WSL2/Docker Desktop), or a failed start only warns — the
# miner still runs (degraded), it doesn't block boot.
require-mps:
ifeq ($(PROFILE),cuda)
	@command -v nvidia-cuda-mps-control >/dev/null 2>&1 || { \
	    echo "warning: nvidia-cuda-mps-control not found on host."; \
	    echo "         GPU miner will fall back to software nonce reduction."; \
	    echo "         Install the NVIDIA driver's MPS utilities to enable SM sharing."; \
	    exit 0; \
	}
	@mkdir -p "$(MPS_PIPE_DIR)" 2>/dev/null || true
	@if pgrep -f nvidia-cuda-mps-control >/dev/null 2>&1; then \
	    echo "MPS control daemon already running (pipe dir: $(MPS_PIPE_DIR))."; \
	else \
	    echo "starting NVIDIA MPS control daemon (pipe dir: $(MPS_PIPE_DIR))..."; \
	    if CUDA_MPS_PIPE_DIRECTORY="$(MPS_PIPE_DIR)" nvidia-cuda-mps-control -d; then \
	        echo "MPS control daemon started."; \
	    else \
	        echo "warning: failed to start MPS daemon (may need root, or host is WSL2/Docker Desktop)."; \
	        echo "         Miner will fall back to software nonce reduction."; \
	    fi; \
	fi
endif

# Fails unless the dev chain mines a qblock within QBLOCK_TIMEOUT seconds:
# the end-to-end check that seeding, faucet funding, miner registration and a
# family proof all worked. Reads QuantumPow.QBlockCount through Caddy's /rpc.
localdev-check:
	python3 scripts/wait-qblock.py http://localhost:20049/rpc $(QBLOCK_TIMEOUT)

# Live Quip Testnet. Plain `docker compose` is testnet now (the localdev
# override is opt-in via -f docker-compose.localdev.yml, not auto-loaded).
# PROFILE=cuda also starts the host MPS daemon first (require-mps).
# --remove-orphans stops containers for services this file no longer
# defines (quip-caddy, quip-postgres, quip-syslog before the dashboard image
# absorbed them). Left running, they hold the ports the dashboard binds.
testnet: require-env require-mps
	$(COMPOSE) --profile $(PROFILE) pull
	$(COMPOSE) --profile $(PROFILE) up -d --remove-orphans
	@echo ""
	@echo "testnet stack up. tail logs: make logs"

# Self-contained dev chain. Layers docker-compose.localdev.yml on top of the
# base docker-compose.yml to flip the validator to --chain=dev and pull
# quip-faucet into the cpu/cuda profiles. Order matters: validator+faucet
# must produce blocks before sudo seeding; seeding must complete before the
# miner bootstraps (so DefaultTopology + the difficulty are live when the
# miner queries them).
localdev: require-env down clean-chain
	# Localdev is config-driven: replace data/config.toml with the dev
	# variant (colocated faucet) before the miner boots. The localdev
	# stack is self-contained, so clobbering the config is by design.
	mkdir -p data
	cp config/localdev.$(PROFILE).toml data/config.toml
	# Ask the registry which tag is newest per image. Any QUIP_*_TAG already
	# set in .env or the environment is passed through, not overridden. The
	# script writes the file itself rather than taking a `>` redirect, so it can
	# read the previous run's tags and reuse them when the registry is down.
	python3 scripts/newest-tags.py $(TAGS_ENV)
	@echo "localdev image tags:"
	@cat $(TAGS_ENV)
	$(COMPOSE_TAGGED) --profile $(PROFILE) pull
	# dashboard first-class here: it holds the collector, and nothing else
	# waits for it, so starting it late would drop the validator's first lines.
	$(COMPOSE_TAGGED) --profile $(PROFILE) up -d --remove-orphans dashboard quip-validator quip-faucet
	# Wait for the validator's healthcheck (RPC up, not syncing) instead of
	# guessing a delay. seed-chain then waits for its motion's inclusion and
	# checks DefaultTopology itself, so a failed seed stops make here.
	$(COMPOSE_TAGGED) --profile $(PROFILE) up -d --wait --wait-timeout 300 quip-validator
	$(COMPOSE_TAGGED) --profile $(PROFILE) run --rm \
	    --entrypoint quip-coordinator $(PROFILE) seed-chain \
	    --validator ws://quip-validator:9944 --sudo-key $(SUDO_KEY)
	# The cpu/cuda miner self-bootstraps (register + fund) on startup.
	# Topology must already be seeded above, otherwise the miner's
	# self-bootstrap fails inside its retry loop.
	$(COMPOSE_TAGGED) --profile $(PROFILE) up -d --remove-orphans
	@echo "waiting for the first qblock (funding, registration, a family proof)..."
	$(MAKE) --no-print-directory localdev-check
	@echo ""
	@echo "localdev stack up. tail logs: tail -F data/logs-localdev/quip-node.log"
	@echo ""
	@echo "  dashboard            : http://localhost:20049/"
	@echo "  miner REST (v1)      : http://localhost:20049/api/v1/"
	@echo "  faucet (POST)        : http://localhost:20049/api/faucet/request"
	@echo "  substrate RPC        : http://localhost:20049/rpc  (HTTP + WS)"

# v0.1 → v0.2 config converter. Renames [global] → [miner], drops P2P/TLS
# keys that no longer have a consumer (substrate validator owns p2p now),
# and preserves the backend tables ([cpu], [gpu], [cuda.N], [qpu], [dwave],
# ...) verbatim. The original data/ contents are moved into
# data/.v0.1_backup/ so nothing is lost. Existing [miner] configs are
# backfilled too. An explicit faucet_url = "" preserves auto-funding opt-out;
# an absent key can gain the default on a later run. See README migration notes.
updateconfig:
	@test -d "$(DATA)" || { echo "error: $(DATA) is not a directory. Override with DATA=path/to/data."; exit 1; }
	python3 scripts/upgrade-config.py "$(DATA)"

# Docker fallback for hosts on Python < 3.11 (e.g. Ubuntu 22.04, which ships
# 3.10 and so doesn't have stdlib `tomllib`). python:3.12-alpine is ~20MB
# and ships tomllib — no pip install needed because the script is stdlib-only.
# Only data/ is mounted: sibling .env values are neither harvested nor migrated.
updateconfig-docker:
	@test -d "$(DATA)" || { echo "error: $(DATA) is not a directory. Override with DATA=path/to/data."; exit 1; }
	docker run --rm \
	    -v "$(abspath $(DATA)):/data" \
	    -v "$(CURDIR)/scripts/upgrade-config.py:/upgrade-config.py:ro" \
	    python:3.12-alpine \
	    python3 /upgrade-config.py /data

pull: require-env
	$(COMPOSE) --profile $(PROFILE) pull

# Tear down BOTH stacks. testnet (default project) and localdev
# (-p quip-localdev) now live in separate project namespaces, so each must be
# torn down on its own. Harmless on hosts that only ran one of them — compose
# no-ops on a project with nothing running.
down:
	$(COMPOSE) --profile $(PROFILE) --profile faucet down --remove-orphans
	$(COMPOSE_LOCALDEV) --profile $(PROFILE) --profile faucet down --remove-orphans

logs:
	@if [ -f data/logs/quip-node.log ]; then \
	    tail -F -n 200 data/logs/quip-node.log; \
	else \
	    echo "data/logs/quip-node.log not present yet; falling back to compose logs"; \
	    $(COMPOSE) logs -f --tail=50; \
	fi

# `trash` keeps wiped chains recoverable via macOS Trash per global preference;
# the rm fallback covers Linux/CI hosts without `trash` installed.
clean-chain:
	@if command -v trash >/dev/null 2>&1; then \
	    trash data/aglais-120-chain-db/chains 2>/dev/null || true; \
	else \
	    rm -rf data/aglais-120-chain-db/chains; \
	fi

# Full reset. Tears the stack down, wipes the chain, removes the Postgres
# volumes left from before the dashboard moved to its embedded store
# (aglais-pgdata, quip-localdev-pgdata), and clears dashboard-data-120 and
# dashboard-data-localdev so both indexers re-sync from scratch. Destructive
# — do not run on a production node without a backup of dashboard-data-120.
clean: down clean-chain
	-docker volume rm aglais-pgdata quip-localdev-pgdata 2>/dev/null
	@if command -v trash >/dev/null 2>&1; then \
	    trash dashboard-data-120 dashboard-data-localdev 2>/dev/null || true; \
	else \
	    rm -rf dashboard-data-120 dashboard-data-localdev; \
	fi

# Answer "what will I actually pull" in one command. CHANNEL names a moving
# tag, so the reference alone does not say which build it resolves to. Honors
# CHANNEL and any QUIP_*_TAG pin exactly as `up` would, because it asks compose
# rather than reimplementing the rules.
show-channel:
	@echo "CHANNEL=$${CHANNEL:-beta} (unset means beta)"
	@docker compose --profile cpu --profile cuda --profile faucet config 2>/dev/null \
	    | grep -E '^[[:space:]]+image: registry' \
	    | sed 's/^[[:space:]]*image: /  /' | sort -u
