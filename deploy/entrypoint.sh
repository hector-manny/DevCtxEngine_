#!/bin/sh
# Entrypoint for the DevCtxEngine dashboard container.
#
# Serves the web dashboard (call-graph + memories) for the demo index baked
# into the image. Binds 0.0.0.0 on $PORT (the host — Fly/Render/Railway — sets
# $PORT; defaults to 8080) because the binary otherwise listens on loopback and
# would be unreachable from outside the container.
set -eu

PORT="${PORT:-8080}"

# --- Optional: team-shared memories over Supabase -------------------------
# Set these on the host to route the shared memory tiers (group/global) to a
# team Supabase project instead of the per-container store. A shared store needs
# an API embedding provider so every teammate produces identical vectors — see
# docs/14-team-sharing-supabase.md. Provide OPENAI_API_KEY (or VOYAGE_API_KEY)
# on the host as well.
if [ -n "${DEVCTX_SUPABASE_URL:-}" ] && [ -n "${DEVCTX_SUPABASE_KEY:-}" ]; then
    MEM_PROVIDER="${DEVCTX_MEMORY_PROVIDER:-openai}"
    MEM_MODEL="${DEVCTX_MEMORY_MODEL:-text-embedding-3-small}"
    mkdir -p "${DEVCTX_HOME}"
    cat > "${DEVCTX_HOME}/config.yaml" <<YAML
memory:
  provider: ${MEM_PROVIDER}
  model: ${MEM_MODEL}
shared:
  backend: supabase
  url: ${DEVCTX_SUPABASE_URL}
YAML
    echo "devctx: shared memories -> Supabase (${DEVCTX_SUPABASE_URL}, model ${MEM_PROVIDER}/${MEM_MODEL})"
    # The central daemon owns the shared store; start it so the first team
    # recall does not pay a cold start and config errors surface now.
    devctx serve --central >/tmp/devctx-central.log 2>&1 &
else
    echo "devctx: shared memories stay local (set DEVCTX_SUPABASE_URL/KEY/TEAM to use a team Supabase)"
fi

echo "devctx: serving dashboard on http://0.0.0.0:${PORT}"
exec devctx web --addr "0.0.0.0:${PORT}" --no-open
