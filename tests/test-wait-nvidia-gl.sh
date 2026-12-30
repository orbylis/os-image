#!/bin/bash
# ci/wait-nvidia-gl.sh against a made-up index and a stand-in for gh
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; cat "$tmp/log" >&2 || true; exit 1; }
index() {    # index <ref>...
    jq -n '{Results: [{Images: [$ARGS.positional[] | {Labels: {"org.flatpak.ref": ("runtime/" + . + "/x86_64/f45")}}]}]}' \
        --args "$@" > "$tmp/index.json"
}
p=org.fedoraproject.Platform
mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
case "$1 $2" in
    "workflow run") echo "$*" >> "$TMP/dispatched"; [ ! -e "$TMP/next.json" ] || mv "$TMP/next.json" "$TMP/index.json" ;;
    "run list") echo 0 ;;
esac
GH
chmod +x "$tmp/bin/gh"
run() { rm -f "$tmp/dispatched"; TMP=$tmp PATH="$tmp/bin:$PATH" FLATPAK_INDEX="file://$tmp/index.json" POLL=0 GRACE=0 TIMEOUT=20 \
    "$root/ci/wait-nvidia-gl.sh" 620.85.02 27.0 > "$tmp/log" 2>&1; }
count() { [ -e "$tmp/dispatched" ] && wc -l < "$tmp/dispatched" || echo 0; }

index $p.GL.nvidia-620-85-02 $p.GL32.nvidia-620-85-02
run || fail "already published"
[ "$(count)" = 0 ] || fail "nothing to build"

index $p.GL.nvidia-620-70-10 $p.GL32.nvidia-620-70-10
cp "$tmp/index.json" "$tmp/old.json"; index $p.GL.nvidia-620-85-02 $p.GL32.nvidia-620-85-02; mv "$tmp/index.json" "$tmp/next.json"
mv "$tmp/old.json" "$tmp/index.json"
run || fail "built on request"
[ "$(count)" = 1 ] && grep -q 'version=620.85.02' "$tmp/dispatched" || fail "one dispatch with the version"

index $p.GL.nvidia-620-85-02    # the 32-bit one is missing
! run || fail "half published must not pass"
[ "$(count)" = 3 ] || fail "gives up after three builds, dispatched $(count)"
echo "ok: the NVIDIA extension gate"
