#!/bin/bash
# No two shortcuts may claim the same accelerator, including the proposed auto-tiling ones.
# Needs the source tree of the sibling repos and the GNOME schemas; skips when they are not there.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."

schemas=""
for dir in /usr/share/glib-2.0/schemas /run/host/usr/share/glib-2.0/schemas; do
    [ -f "$dir/org.gnome.desktop.wm.keybindings.gschema.xml" ] && { schemas="$dir"; break; }
done

for need in orbylis-gala/data/gala.gschema.xml orbylis-dock/data/dock.gschema.xml \
            orbylis-wingpanel/schemas orbylis-default-settings/overrides; do
    [ -e "$root/$need" ] || { echo "skip: keybinding conflicts ($need not checked out)"; exit 0; }
done
[ -n "$schemas" ] || { echo "skip: keybinding conflicts (no GNOME schemas installed)"; exit 0; }

python3 -I "$here/keybinding_conflicts.py" \
    --allow "$here/fixtures/keybinding-conflicts.allow" \
    --extra "$here/fixtures/tiling-keybindings.txt" \
    "$root/orbylis-gala/data/gala.gschema.xml" \
    "$root/orbylis-dock/data/dock.gschema.xml" \
    "$root/orbylis-wingpanel/schemas" \
    "$root/orbylis-default-settings/overrides" \
    "$schemas/org.gnome.desktop.wm.keybindings.gschema.xml" \
    "$schemas/org.gnome.mutter.gschema.xml" \
    "$schemas/org.gnome.mutter.wayland.gschema.xml" \
    "$schemas/org.gnome.settings-daemon.plugins.media-keys.gschema.xml"
echo "ok: keybinding conflicts"
