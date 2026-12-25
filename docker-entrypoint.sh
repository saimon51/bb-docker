#!/usr/bin/env bash
# Prepares the home volume (agents, Rust, sign-in), then starts bb.
set -euo pipefail

# `docker run <image> bash` and friends run as given.
if [[ "${1:-}" != "bb-app" ]]; then
  exec "$@"
fi
shift

data_dir="${BB_DATA_DIR:-$HOME/.bb}"
sign_in_marker="$data_dir/.docker-sign-in-configured"
setup_flag=/tmp/bb-setup # the image's HEALTHCHECK reports "not ready" while this exists
port=38886               # container side; publish it elsewhere with BB_PORT
log() { echo "[entrypoint] $*"; }

install_codex() { npm install -g --no-audit --no-fund @openai/codex@latest; }

install_claude() {
  local installer
  installer="$(curl -fsSL https://claude.ai/install.sh)" && bash -c "$installer"
}

install_rust() {
  rustup toolchain install "$1" --profile minimal \
    --component clippy,rustfmt,rust-src,rust-analyzer && rustup default "$1"
}

# Runs one install quietly. A failure is reported but does not stop bb: the
# install is tried again on the next start.
step() {
  local name="$1" out
  shift
  log "Installing $name"
  if out="$("$@" 2>&1)"; then
    log "Installed $name"
  else
    log "WARNING: could not install $name; it will be retried on the next start"
    tail -n 5 <<<"$out"
  fi
}

install_missing_tools() {
  [[ -x "$NPM_CONFIG_PREFIX/bin/codex" ]] || step "Codex" install_codex &
  [[ -x "$HOME/.local/bin/claude" ]] || step "Claude Code" install_claude &

  # RUST_CHANNEL wins when set. Otherwise keep whatever `rustup default` the
  # user chose, and start with stable.
  local channel="${RUST_CHANNEL:-}"
  if [[ -z "$channel" ]] && ! rustc --version >/dev/null 2>&1; then channel=stable; fi
  if [[ -n "$channel" ]]; then
    if rustup run "$channel" rustc --version >/dev/null 2>&1; then
      rustup default "$channel" >/dev/null 2>&1
    else
      step "Rust ($channel)" install_rust "$channel" &
    fi
  fi
  wait
}

run_bb=(bb-app --no-in-app-updates --server-port "$port")

# bb ships with sign-in off, and an open bb server gives anyone who can reach it
# a shell and your agent logins. Turn it on while bb listens only inside the
# container, before the port opens.
require_sign_in() {
  log "First run: turning on Require sign-in before opening the port"
  "${run_bb[@]}" --server-bind-host 127.0.0.1 >/dev/null &
  local pid=$! ready=
  trap 'kill -TERM "$pid" 2>/dev/null; wait "$pid"; exit 143' TERM INT

  for _ in {1..120}; do
    if curl -fsS "http://127.0.0.1:$port/health" >/dev/null 2>&1; then ready=1; break; fi
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.5
  done
  [[ -n "$ready" ]] || { log "bb did not start; see $data_dir/logs"; kill "$pid" 2>/dev/null || true; return 1; }

  bb settings experiment serverRoutes true >/dev/null
  bb access require-sign-in on
  kill -TERM "$pid"
  wait "$pid" || true
  trap - TERM INT
  touch "$sign_in_marker"
}

touch "$setup_flag"
mkdir -p "$data_dir"
if [[ -n "${GIT_USER_NAME:-}" ]]; then git config --global user.name "$GIT_USER_NAME"; fi
if [[ -n "${GIT_USER_EMAIL:-}" ]]; then git config --global user.email "$GIT_USER_EMAIL"; fi

install_missing_tools

if [[ "${BB_REQUIRE_SIGN_IN:-true}" == "true" ]]; then
  # A failure here stops the container instead of starting an open server.
  [[ -e "$sign_in_marker" ]] || require_sign_in
  log "To sign a browser in, run: docker compose exec bb bb access pair --url <address you open bb at>"
else
  log "WARNING: BB_REQUIRE_SIGN_IN is not 'true'; this image will not turn sign-in on"
fi

rm -f "$setup_flag"
exec "${run_bb[@]}" --server-bind-host 0.0.0.0 "$@"
