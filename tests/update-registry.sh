#!/bin/bash
set -euo pipefail

updater="$(cd "$(dirname "$0")/.." && pwd)/update-near.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export ENV_FILE="$tmp/node.env" TRACE="$tmp/commands"
cat > "$ENV_FILE" <<'ENV'
OPERATOR_NAME=test
TELEGRAM_BOT_TOKEN=test
TELEGRAM_CHAT_ID=test
TELEGRAM_FLEET_BOT_TOKEN=
TELEGRAM_FLEET_CHAT_ID=
SERVICE_NAME=neard-test
IMAGE_NAME=nearcore
IMAGE_REGISTRY=ghcr.io/example
DOCKER_BUILD_CONTEXT=/unused
BUILD_MODE=pull
VERSION_FILE=${ENV_FILE%/*}/version
STAGED_FILE=${ENV_FILE%/*}/staged
PAUSE_FILE=${ENV_FILE%/*}/pause
AUDIT_LOG=${ENV_FILE%/*}/audit
STABILIZATION_WAIT=0
ENV

docker() {
    echo "docker $*" >> "$TRACE"
    case "$1 $2" in
        'image inspect') [[ "$cached" == yes ]] ;;
        'manifest inspect') [[ -z "$registry_reply" ]] || { echo "$registry_reply" >&2; return 1; } ;;
        pull*) [[ "$pull_ok" == yes ]] ;;
        tag*|images*) return 0 ;;
        *) return 99 ;;
    esac
}

curl() {
    case "$*" in
        *releases/latest*) echo '{"tag_name":"2.0.1"}' ;;
        *releases/tags*) echo "{\"body\":\"DATABASE_UPGRADE: $database SECURITY_UPGRADE: $security\"}" ;;
        *api.telegram.org*) echo "telegram $*" >> "$TRACE" ;;
        *method*) echo "{\"result\":{\"sync_info\":{\"latest_block_height\":$height}}}" ;;
        */status*) echo '{"sync_info":{"epoch_start_height":100000}}' ;;
        */metrics*) echo 'near_peer_connections{tier="T2"} 40' ;;
        *) return 99 ;;
    esac
}

systemctl() { echo "systemctl $*" >> "$TRACE"; }
export -f docker curl systemctl
export registry_reply='' cached=no pull_ok=yes height=100010 database=FALSE security=FALSE

check() {
    local rc=0
    printf '2.0.0' > "$tmp/version"
    : > "$TRACE"
    : > "$tmp/audit"
    "$updater" > "$tmp/output" 2>&1 || rc=$?
    [[ "$rc" == "$1" ]] && grep -Fq "$2" "$tmp/audit" &&
        ! grep -Eq "$3" "$TRACE" && [[ "$(cat "$tmp/version")" == "$4" ]] ||
        { cat "$tmp/output" >&2; return 1; }
}

registry_reply='manifest unknown' check 0 'WAIT-IMAGE' 'telegram|docker pull|systemctl' 2.0.0
database=TRUE registry_reply='manifest unknown' check 0 'WAIT-IMAGE' 'telegram|docker pull|systemctl' 2.0.0
[[ ! -e "$tmp/staged" ]]
security=TRUE registry_reply='manifest unknown' check 0 'WAIT-IMAGE' '\[FAIL\]|systemctl' 2.0.0
grep -Fq '[SECURITY]' "$TRACE"
for registry_reply in 'unauthorized' 'connection refused' '429 Too Many Requests'; do
    check 1 'FAIL manifest check' 'docker pull|systemctl' 2.0.0
    grep -Fq '[FAIL]' "$TRACE"
done
registry_reply=''
pull_ok=no check 1 'FAIL docker pull' 'systemctl' 2.0.0
grep -Fq '[FAIL]' "$TRACE"
height=140000 check 0 'POSTPONE epoch' 'docker pull|systemctl' 2.0.0
check 0 'OK healthy' '\[FAIL\]' 2.0.1
cached=yes check 0 'OK healthy' 'manifest inspect|docker pull' 2.0.1
database=TRUE check 0 'STAGED 2.0.1' 'systemctl' 2.0.0
[[ "$(cat "$tmp/staged")" == 2.0.1 ]]
