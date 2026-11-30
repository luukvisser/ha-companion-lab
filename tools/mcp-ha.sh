#!/bin/bash
# mcp-ha.sh [install | --write]: runs ha-mcp (github.com/homeassistant-ai/ha-mcp, MIT) as an MCP
# server over stdio for an AI agent, against the lab's OWN Home Assistant only. The server runs in
# the network namespace of the stack's lab-proxy container, pinned by its ID, where the stack's
# lockdown leaves only the lab's own network: it cannot reach another Home Assistant, this machine's
# other services, or the internet. It uses the stack's own token ($LAB_HA_DATA/token); HA_URL and
# HA_TOKEN_FILE, which `./lab up --own-ha` points at another Home Assistant, are not used.
# Read-only by default: ha-mcp's READ_ONLY_MODE hides the write tools and blocks every write call.
# --write allows writes to that throwaway instance. The update checks (ha-mcp's and its bundled
# FastMCP's) and ha-mcp's settings web page are off.
#
#   tools/mcp-ha.sh install   once: ha-mcp and its dependencies as wheels by version and hash
#                             (tools/mcp-ha/requirements.txt) into $LAB_STATE_DIR/mcp-ha
#   tools/mcp-ha.sh           the server, read-only (an MCP client starts this)
#   tools/mcp-ha.sh --write   the server, with writes allowed
#
# stdout carries the MCP protocol only: every message of this script goes to stderr. The token is
# never on a command line or in a container's environment: the server's container reads it from
# the mounted token file, and it is never printed. lab.env is sourced as code (lib.sh): it is
# trusted like this script.
set -euo pipefail
. "$(dirname "$0")/../lib.sh"
IMAGE=python:3.14-slim@sha256:f57c4c23b985d95deea5bc5249e2f9c8a512b4cc9d5d3fd31900cbd2f5f0a604
PROJECT=ha-companion-lab-stack
DIR="$LAB_STATE_DIR/mcp-ha"
SITE="$DIR/venv/lib/python3.14/site-packages"
say() { echo "mcp-ha: $*" >&2; }
[[ "$DIR" == /* ]] || { say "LAB_STATE_DIR must be an absolute path"; exit 1; }
# Only a local Docker daemon: the checks below, the install and the server must see this machine.
[ -z "${DOCKER_HOST:-}" ] && [[ "$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null)" == unix://* ]] ||
  { say "only a local Docker daemon (no DOCKER_HOST, a unix:// context); refusing"; exit 1; }

case "${1:-}" in
  install)
    [ -z "$(docker ps -q --filter name=lab-mcp-ha-)" ] || { say "a server is running: stop it first"; exit 1; }
    mkdir -p "$DIR" && rm -rf "$DIR/venv.new"
    # Built aside and moved into place only when pip succeeded: a failed install leaves no venv.
    docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$DIR:/v" \
      -v "$LAB_ROOT/tools/mcp-ha/requirements.txt:/r.txt:ro" "$IMAGE" sh -c \
      'python -m venv /v/venv.new && /v/venv.new/bin/pip install -q --disable-pip-version-check --require-hashes --no-deps --only-binary :all: -r /r.txt' >&2
    rm -rf "$DIR/venv" && mv "$DIR/venv.new" "$DIR/venv"
    say "installed $(grep -m1 '^ha-mcp==' "$LAB_ROOT/tools/mcp-ha/requirements.txt" | cut -d' ' -f1) into $DIR (remove: rm -rf $DIR)"
    exit 0
    ;;
  "") read_only=true ;;
  --write) read_only=false ;;
  *) say "usage: tools/mcp-ha.sh [install | --write]"; exit 2 ;;
esac

compgen -G "$SITE/ha_mcp-*.dist-info" >/dev/null || { say "not installed: run tools/mcp-ha.sh install"; exit 1; }

# Only the lab's own instance. Nothing is sent to Home Assistant before these pass:
# lab-ha and lab-proxy are the stack's own containers (compose project and service), they run,
# lab-proxy publishes LAB_HA_PORT, and lab-proxy's namespace has the lockdown loaded.
container_of() { # <name> <service>: prints the ID if it is the stack's running container
  docker inspect -f "{{.Id}}|{{.State.Running}}|{{index .Config.Labels \"com.docker.compose.project\"}}|{{index .Config.Labels \"com.docker.compose.service\"}}" "$1" 2>/dev/null |
    awk -F'|' -v p="$PROJECT" -v s="$2" '$2 == "true" && $3 == p && $4 == s { print $1 }' || true
}
[ -n "$(container_of lab-ha homeassistant)" ] ||
  { say "the stack's Home Assistant (lab-ha, project $PROJECT) does not run: ./lab up"; exit 1; }
proxy=$(container_of lab-proxy proxy)
[ -n "$proxy" ] || { say "the stack's lab-proxy (project $PROJECT) does not run: ./lab up"; exit 1; }
started=$(docker inspect -f '{{.State.StartedAt}}' "$proxy")
[ "$(docker port "$proxy" 8123/tcp 2>/dev/null | head -1)" = "127.0.0.1:$LAB_HA_PORT" ] ||
  { say "127.0.0.1:$LAB_HA_PORT is not lab-proxy's port; refusing"; exit 1; }
# nft from the proxy's own image (the stack's image, which has it)
docker run --rm --pull never --network "container:$proxy" --cap-add NET_ADMIN --entrypoint nft \
  "$(docker inspect -f '{{.Image}}' "$proxy")" list table inet lab_lockdown >/dev/null 2>&1 ||
  { say "no lockdown in lab-proxy's network (restarted?): stack/stack.sh lockdown"; exit 1; }
token_file="$LAB_HA_DATA/token"
[ -s "$token_file" ] || { say "no token at $token_file"; exit 1; }
# --noproxy: a proxy from the environment must never receive the token
code=$(curl -s --noproxy '*' -o /dev/null -w '%{http_code}' -m 5 \
  -H @<(printf 'Authorization: Bearer %s\n' "$(cat "$token_file")") "http://127.0.0.1:$LAB_HA_PORT/api/") || true
[ "$code" = 200 ] || { say "127.0.0.1:$LAB_HA_PORT did not accept the lab's token (HTTP $code); refusing"; exit 1; }
# A restart gives the container a fresh namespace without the lockdown: refuse if one happened
# since the start time read above (one in the moment before the server starts is not caught).
[ "$(docker inspect -f '{{.State.StartedAt}}' "$proxy")" = "$started" ] ||
  { say "lab-proxy restarted during the checks; refusing"; exit 1; }
say "ha-mcp on the lab's Home Assistant, in lab-proxy's network, read-only: $read_only"

# In lab-proxy's namespace, Home Assistant is the proxy's own port 8123 on loopback. The token
# comes from the mounted file into the server's process only.
exec docker run --rm -i --name "lab-mcp-ha-$$" --network "container:$proxy" \
  --cap-drop ALL --security-opt no-new-privileges --read-only --tmpfs /tmp --pids-limit 256 \
  --cpu-shares 256 --memory 1g --memory-swap 1g -u "$(id -u):$(id -g)" -e HOME=/tmp \
  -e HOMEASSISTANT_URL=http://127.0.0.1:8123 -e READ_ONLY_MODE="$read_only" \
  -e HA_MCP_DISABLE_UPDATE_CHECK=1 -e HA_MCP_DISABLE_SETTINGS_UI=1 -e FASTMCP_CHECK_FOR_UPDATES=off \
  -e FASTMCP_SHOW_SERVER_BANNER=false -e HA_MCP_CONFIG_DIR=/tmp/ha-mcp \
  -e HTTP_PROXY= -e HTTPS_PROXY= -e ALL_PROXY= -e http_proxy= -e https_proxy= -e all_proxy= \
  -e NO_PROXY='*' -e no_proxy='*' \
  -v "$token_file:/run/lab-token:ro" -v "$DIR/venv:$DIR/venv:ro" "$IMAGE" \
  sh -c 'HOMEASSISTANT_TOKEN=$(cat /run/lab-token); export HOMEASSISTANT_TOKEN; exec "$0" -I -m ha_mcp' \
  "$DIR/venv/bin/python"
