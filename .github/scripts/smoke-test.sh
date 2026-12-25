#!/usr/bin/env bash
# Starts an image the way a new user would and checks that it works.
# Needs internet access: the first start downloads the agents and Rust.
#
# Usage: smoke-test.sh <image> <expected bb version> [extra docker run options]
set -euo pipefail
image="$1" version="$2"
shift 2
name="bb-smoke-$$"

cleanup() {
  local status=$?
  if ((status)); then docker logs --tail 60 "$name" || true; fi
  docker rm -fv "$name" >/dev/null 2>&1 || true
  exit "$status"
}
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
in_bb() { docker exec "$name" bash -lc "$1"; }

docker run -d --name "$name" --hostname bb --security-opt no-new-privileges "$@" "$image" >/dev/null

health=
for _ in {1..300}; do
  health="$(docker inspect -f '{{.State.Status}} {{.State.Health.Status}}' "$name")"
  case "$health" in "running healthy" | exited*) break ;; esac
  sleep 1
done
[[ "$health" == "running healthy" ]] || fail "container is $health"

[[ "$(in_bb 'bb --version')" == "$version" ]] || fail "bb is $(in_bb 'bb --version'), expected $version"
in_bb 'codex --version && claude --version && gh --version | head -1 && git lfs version'
in_bb 'cargo new -q /tmp/hello && cd /tmp/hello && cargo run -q && cargo clippy -q && cargo fmt --check'

# Sign-in must be on: no answer without credentials, but the local CLI gets in.
status="$(in_bb 'curl -s -o /dev/null -w "%{http_code}" http://127.0.0.1:38886/api/v1/projects')"
[[ "$status" == 401 ]] || fail "API answered $status without a sign-in, expected 401"
in_bb 'bb project list'

# bb must see both agents where it is able to update them.
in_bb 'bb machine provider-cli status bb --json' |
  jq -e '.codex.installSource == "npmGlobal" and .["claude-code"].executablePath == "/home/bb/.local/bin/claude"' >/dev/null ||
  fail "bb cannot manage the agents"

docker stop -t 30 "$name" >/dev/null
[[ "$(docker inspect -f '{{.State.ExitCode}}' "$name")" == 0 ]] || fail "bb did not stop cleanly"
echo "PASS: $image runs bb $version"
