#!/bin/bash
# Orbylis Desktop: encrypt the installed system volume in place, when the Disks page asked for it with the
# orbylis.encrypt kernel argument. Does nothing on any other boot.

check() {
    return 0
}

depends() {
    echo crypt systemd-ask-password tpm2-tss
    return 0
}

install() {
    inst_multiple cryptsetup btrfs resize2fs e2fsck wipefs grep blkid blockdev mount umount mktemp systemd-ask-password systemd-creds
    inst_simple "$moddir/orbylis-encrypt-root" /usr/libexec/orbylis-encrypt-root
    inst_simple "$moddir/orbylis-encrypt-root.service" "$systemdsystemunitdir/orbylis-encrypt-root.service"
    $SYSTEMCTL -q --root "$initdir" add-wants initrd.target orbylis-encrypt-root.service
}
