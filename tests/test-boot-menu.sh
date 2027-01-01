#!/bin/bash
# orbylis-boot-menu against a scratch GRUB directory: the block is added once, other content is kept, and the pending
# flag is cleared. Needs grub2-editenv.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
export ORBYLIS_GRUB_DIR=$work
menu=$here/rootfs/usr/libexec/orbylis-boot-menu
fail() { echo "FAIL: $*" >&2; exit 1; }

"$menu" install
[ "$(grep -c '>>> orbylis-boot-menu' "$work/custom.cfg")" = 1 ] || fail "no block in a new custom.cfg"
grep -q 'set timeout_style=hidden' "$work/custom.cfg" || fail "the menu is not hidden"

printf "set timeout=5\nmenuentry 'Windows' {\n  true\n}\n" > "$work/custom.cfg"
"$menu" install; "$menu" install
[ "$(grep -c '>>> orbylis-boot-menu' "$work/custom.cfg")" = 1 ] || fail "the block was added twice"
head -1 "$work/custom.cfg" | grep -qx 'set timeout=5' && grep -q "menuentry 'Windows'" "$work/custom.cfg" \
    || fail "other content was lost"

printf "# >>> oculus-boot-menu (old)\nset boot_pending=1\n# <<< oculus-boot-menu\nmenuentry 'Windows' {\n  true\n}\n" > "$work/custom.cfg"
"$menu" install
! grep -q oculus-boot-menu "$work/custom.cfg" || fail "the block from before the rename was kept"
grep -q "menuentry 'Windows'" "$work/custom.cfg" || fail "other content was lost with the old block"

printf "# >>> oculus-boot-menu (cut short)\nmenuentry 'Windows' {\n  true\n}\n" > "$work/custom.cfg"
"$menu" install
grep -q "menuentry 'Windows'" "$work/custom.cfg" || fail "an unfinished old block took the rest with it"

grub2-editenv "$work/grubenv" create
grub2-editenv "$work/grubenv" set boot_pending=1
"$menu" good
! grub2-editenv "$work/grubenv" list | grep -q boot_pending || fail "boot_pending was not cleared"
if command -v grub2-script-check >/dev/null; then grub2-script-check "$work/custom.cfg" || fail "GRUB cannot read it"; fi
echo "boot menu: ok"
