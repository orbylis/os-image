#!/bin/bash
# nvidia/lib.sh kernel_install: a kernel that has left Fedora's repos comes from Koji's signed copy and is installed only
# if every package carries this Fedora's signature. dnf, curl, rpm and rpmkeys are stand-ins.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/keys"
echo 'VERSION_ID=45' >"$tmp/os-release"
: >"$tmp/keys/RPM-GPG-KEY-fedora-45-primary"
cat >"$tmp/bin/dnf" <<'P'
#!/bin/bash
echo "dnf $*" >>"$LOG"
case "$*" in *.rpm*) exit 0 ;; *) exit 1 ;; esac # not in the repos; installing files works
P
cat >"$tmp/bin/curl" <<'P'
#!/bin/bash
echo "curl ${!#}" >>"$LOG"
while [ "$1" != -o ]; do shift; done; : >"$2"
P
printf '#!/bin/sh\necho 4f50a6114cd5c6976a7f1179655a4b02f577861e\n' >"$tmp/bin/rpm"
cat >"$tmp/bin/rpmkeys" <<'P'
#!/bin/bash
echo "rpmkeys $*" >>"$LOG"
case "$*" in *--checksig*) [[ "${!#}" != *"${UNSIGNED:-none}"* ]] ;; esac
P
chmod +x "$tmp/bin/"*
fail() { echo "FAIL: $*"; cat "$tmp/log"; exit 1; }
run() {
    : >"$tmp/log"
    LOG="$tmp/log" UNSIGNED="${1:-}" OS_RELEASE="$tmp/os-release" FEDORA_KEYS="$tmp/keys" PATH="$tmp/bin:$PATH" \
        bash -c '. "$0/nvidia/lib.sh"; kernel_install 7.3.11-300.fc45 x86_64 kernel kernel-core' "$root" 2>/dev/null
}
run || fail "signed packages must install"
grep -qF 'curl https://kojipkgs.fedoraproject.org/packages/kernel/7.3.11/300.fc45/data/signed/f577861e/x86_64/kernel-core-7.3.11-300.fc45.x86_64.rpm' "$tmp/log" \
    || fail "not Koji's signed copy"
grep -q 'rpmkeys .*_pkgverify_level signature --checksig .*kernel-core.rpm' "$tmp/log" || fail "signature not required"
grep -q 'dnf .*kernel-core.rpm' "$tmp/log" || fail "not installed"
! run kernel-core || fail "an unsigned package must stop the build"
! grep -q 'dnf .*\.rpm' "$tmp/log" || fail "nothing may be installed after a failed check"
echo "kernel from Koji: ok"
