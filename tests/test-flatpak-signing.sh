#!/bin/bash
# The Orbylis Apps remote checks signatures, on new installations and (orbylis-flatpak-signing) existing ones.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root="$here/../rootfs"
fail() { echo "FAIL: $*" >&2; exit 1; }
repo="$root/etc/flatpak/remotes.d/orbylis.flatpakrepo"
key="$root/usr/share/orbylis/orbylis-apps.gpg"
script="$root/usr/libexec/orbylis-flatpak-signing"

[ "$(sed -n 's/^GPGKey=//p' "$repo" | base64 -d | sha256sum)" = "$(sha256sum < "$key")" ] || fail "remote file and shipped key differ"
grep -qx 'SignatureLookaside=https://flatpak.orbylis.org/sigs' "$repo" || fail "remote file lacks the signature lookaside"
bash -n "$script" && [ -x "$script" ] || fail "orbylis-flatpak-signing is not a runnable script"
grep -qx 'enable orbylis-flatpak-signing.service' "$root/usr/lib/systemd/system-preset/80-orbylis.preset" || fail "service not enabled"

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/flatpak" <<'STUB'
#!/bin/sh
case "$1" in
    remotes) printf 'orbylis\t%s\n' "$STUB_URL" ;;
    *) echo "$*" >> "$STUB_LOG" ;;
esac
STUB
chmod +x "$tmp/flatpak"
run() { STUB_URL=$1 STUB_LOG="$tmp/log" FLATPAK="$tmp/flatpak" ORBYLIS_APPS_KEY="$key" "$script"; }
run oci+https://flatpak.orbylis.org || fail "script failed"
grep -q "^remote-modify --system --gpg-verify --gpg-import=$key --signature-lookaside=https://flatpak.orbylis.org/sigs orbylis$" "$tmp/log" ||
    fail "the remote was not updated: $(cat "$tmp/log" 2>/dev/null)"
rm "$tmp/log"
run oci+https://mirror.example.org || fail "script failed for another URL"
[ ! -e "$tmp/log" ] || fail "a remote pointed elsewhere must be left alone"
echo PASS
