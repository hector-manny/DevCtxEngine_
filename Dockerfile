# syntax=docker/dockerfile:1
#
# DevCtxEngine — container image for the web dashboard.
#
# This is NOT a static site: `devctx` is a Rust binary that owns a DuckDB index
# and serves the dashboard (call-graph + memories) over HTTP. The build compiles
# DuckDB from source and pulls the ONNX Runtime, so it is slow (~20–25 min) and
# memory-hungry (give the builder ≥4 GB RAM). The image bakes a demo index of
# this repository itself so the public URL shows real data and needs no network
# at runtime.
#
# Build:  docker build -t devctxengine .
# Run:    docker run -p 8080:8080 devctxengine   # then open http://localhost:8080

# ---------------------------------------------------------------------------
# Stage 1 — build the `devctx` binary
# ---------------------------------------------------------------------------
FROM rust:1-bookworm AS builder

# g++/make for DuckDB's bundled C++; OpenSSL + pkg-config for hf-hub (native-tls);
# git because the indexer below needs a git repo; ca-certificates for the ort /
# HuggingFace downloads during the build.
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential \
        pkg-config \
        libssl-dev \
        git \
        ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY . .

# Release build, locked to Cargo.lock (same as CI). Needs network: ort downloads
# a prebuilt ONNX Runtime during this step.
RUN cargo build --release --locked -p devctx-cli

# ---------------------------------------------------------------------------
# Stage 2 — bake a demo index so the dashboard has something to show
# ---------------------------------------------------------------------------
FROM builder AS indexer

# Keep all DevCtx state (model cache + central store) in one place we can copy.
ENV DEVCTX_HOME=/devctx-home
ENV PATH="/src/target/release:${PATH}"

WORKDIR /demo
# A clean copy of the source (no build artifacts), turned into a git repo so the
# indexer's `git` calls resolve. `--yes --download` makes init non-interactive
# and fetches the default local embedding model (minilm-l6, ~90 MB, no API key).
RUN cp -a /src/. /demo/ \
    && rm -rf /demo/target /demo/.git \
    && git init -q \
    && git config user.email "build@local" \
    && git config user.name "docker build" \
    && git add -A \
    && git commit -qm "demo snapshot" \
    && devctx init --name devctxengine --yes --download \
    && devctx index --full

# ---------------------------------------------------------------------------
# Stage 3 — slim runtime
# ---------------------------------------------------------------------------
FROM debian:bookworm-slim AS runtime

# libssl3 for the TLS the server links against; git because the index mirrors a
# work tree (branch detection runs `git`); ca-certificates for any HTTPS.
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        libssl3 \
        git \
    && rm -rf /var/lib/apt/lists/*

ENV DEVCTX_HOME=/devctx-home

COPY --from=builder /src/target/release/devctx /usr/local/bin/devctx
COPY --from=indexer /devctx-home /devctx-home
COPY --from=indexer /demo /demo
COPY deploy/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

WORKDIR /demo
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
