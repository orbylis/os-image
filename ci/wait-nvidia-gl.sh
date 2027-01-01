#!/bin/bash
# Returns once the Orbylis Flatpak remote has the NVIDIA GL extensions for a driver version, building them if it must
# (orbylis/flatpak-remote nvidia-gl.yml). Run before an image with that driver gets its release tags: a PC that updates
# to a driver without them loses hardware graphics in every Flatpak app.
#
#   GH_TOKEN=<token with actions:write on flatpak-remote> ci/wait-nvidia-gl.sh <driver-version> <os-version>
set -euo pipefail
nv=${1:?driver version} os=${2:?OS version}
[[ $nv =~ ^[0-9]+(\.[0-9]+)+$ ]] || { echo "wait-nvidia-gl: not a driver version: $nv" >&2; exit 2; }
index=${FLATPAK_INDEX:-https://flatpak.orbylis.org/$os/index/static}
repo=orbylis/flatpak-remote workflow=nvidia-gl.yml
poll=${POLL:-60} timeout=${TIMEOUT:-3000} grace=${GRACE:-900}

# Whether the index lists both extensions (a query string gets past the CDN's cached copy)
published() {
    local json url=$index arch
    case $url in http*) url="$url?t=$(date +%s)" ;; esac
    json=$(curl -fsSL --retry 3 "$url") || return 1
    for arch in GL GL32; do
        jq -e --arg ref "runtime/org.fedoraproject.Platform.$arch.nvidia-${nv//./-}/" \
            'any(.Results[].Images[]?.Labels["org.flatpak.ref"] // empty; startswith($ref))' <<<"$json" >/dev/null || return 1
    done
}
running() { gh run list -R "$repo" -w "$workflow" -L 10 --json status --jq '[.[] | select(.status != "completed")] | length'; }

ref=main
case ${GITHUB_REF_NAME:-} in orbylis/release/*) ref=$GITHUB_REF_NAME ;; esac

start=$SECONDS tries=0 last=
while ! published; do
    [ $((SECONDS - start)) -lt "$timeout" ] || { echo "wait-nvidia-gl: still no extension for $nv after ${timeout}s" >&2; exit 1; }
    # Dispatch at once, and again if no run is left and the index has had time to catch up: GitHub drops a waiting run
    # when another one queues behind it
    if [ -z "$last" ] || { [ $((SECONDS - last)) -ge "$grace" ] && [ "$(running)" = 0 ]; }; then
        [ "$tries" -lt 3 ] || { echo "wait-nvidia-gl: $workflow ran $tries times without publishing $nv" >&2; exit 1; }
        echo "wait-nvidia-gl: building the extension for $nv"
        gh workflow run "$workflow" -R "$repo" --ref "$ref" -f version="$nv"
        tries=$((tries + 1)) last=$SECONDS
    fi
    sleep "$poll"
done
echo "wait-nvidia-gl: the remote has the extension for $nv"
