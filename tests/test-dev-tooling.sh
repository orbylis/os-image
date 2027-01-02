#!/bin/bash
# Static checks for the developer platform (docs/adr/0010-developer-platform.md). Usage: test-dev-tooling.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root="$here/../rootfs"
cf="$here/../Containerfile"
fail() { echo "FAIL: $*" >&2; exit 1; }

# Packages named in the Containerfile
for p in git git-lfs gh git-delta difftastic git-credential-oo7 git-credential-manager gcr mkcert nss-tools podman-docker podman-compose mise \
         ripgrep fd-find bat eza fzf zoxide tmux direnv yq btop just fastfetch libfido2 pcsc-lite yubikey-manager android-tools; do
    grep -qE "(^|[[:space:]])$p([[:space:]\\]|$)" "$cf" || fail "$p is not installed by the Containerfile"
done
# The cloud CLIs are not in the image: mise installs them on first use
! grep -qE '(^|[[:space:]])(awscli2|azure-cli)([[:space:]\\]|$)' "$cf" || fail "the cloud CLIs must come from mise, not the image"
! grep -qxE 'awscli2|azure-cli' "$root/usr/share/orbylis/required-packages.txt" || fail "the cloud CLIs must not be required packages"
grep -q 'jdxcode/mise' "$cf" || fail "mise COPR repo missing"
grep -q 'rm -f /etc/yum.repos.d/copr-jdxcode-mise.repo' "$cf" || fail "mise repo file must not stay in the image"
# session-manager-plugin is AWS's own RPM: pinned to a version and a checksum that is verified before it is installed
grep -qE '^ARG SSM_PLUGIN_VERSION=[0-9.]+$' "$cf" || fail "session-manager-plugin version is not pinned"
grep -qE '^ARG SSM_PLUGIN_SHA256=[0-9a-f]{64}$' "$cf" || fail "session-manager-plugin checksum is not pinned"
grep -q 'sha256sum -c' "$cf" || fail "session-manager-plugin checksum is not verified"
grep -qx 'session-manager-plugin' "$root/usr/share/orbylis/required-packages.txt" || fail "session-manager-plugin is not a required package"

# Presets
u="$root/usr/lib/systemd/user-preset/80-orbylis.preset"
s="$root/usr/lib/systemd/system-preset/80-orbylis.preset"
for unit in gcr-ssh-agent.socket podman.socket orbylis-mkcert-user.service; do grep -qx "enable $unit" "$u" || fail "user preset lacks $unit"; done
for unit in orbylis-mkcert-ca.service pcscd.socket; do grep -qx "enable $unit" "$s" || fail "system preset lacks $unit"; done
for f in usr/lib/systemd/system/orbylis-mkcert-ca.service usr/lib/systemd/user/orbylis-mkcert-user.service; do [ -s "$root/$f" ] || fail "$f missing"; done

# environment.d files: KEY=value lines only
for f in "$root"/etc/environment.d/*.conf; do
    bad=$(grep -vE '^\s*(#|$)|^[A-Z_][A-Z0-9_]*=.+$' "$f" || true)
    [ -z "$bad" ] || fail "$f has malformed lines: $bad"
done
# environment.d cannot expand any ${VARIABLE} (a PATH=${PATH}:... line left a session without a usable PATH)
! grep -rqsF '${' "$root/etc/environment.d" || fail "environment.d files must not reference variables (they are not expanded)"
grep -q 'flatpak/exports/bin' "$root/usr/libexec/orbylis-session-env" || fail "orbylis-session-env must add the Flatpak exports to PATH"
grep -q 'mise/shims' "$root/usr/libexec/orbylis-session-env" || fail "orbylis-session-env must add the mise shims to PATH (apps and IDEs)"
# environment.d cannot expand ${XDG_RUNTIME_DIR} (the user manager does not have it yet), so these are exported by a service
for var in SSH_AUTH_SOCK DOCKER_HOST TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE; do
    ! grep -rqs "^$var=.*XDG_RUNTIME_DIR" "$root/etc/environment.d" || fail "$var must not be set in environment.d with \${XDG_RUNTIME_DIR}"
done
grep -q 'SSH_AUTH_SOCK=\$runtime/gcr/ssh' "$root/usr/libexec/orbylis-session-env" || fail "orbylis-session-env must export SSH_AUTH_SOCK"
grep -q 'DOCKER_HOST=unix://\$runtime/podman/podman.sock' "$root/usr/libexec/orbylis-session-env" || fail "orbylis-session-env must export DOCKER_HOST"
grep -q '^enable orbylis-session-env.service' "$root/usr/lib/systemd/user-preset/80-orbylis.preset" || fail "orbylis-session-env.service must be enabled in the user preset"

# Scripts parse
for f in usr/libexec/orbylis-mkcert-ca usr/libexec/orbylis-mkcert-user usr/bin/orbylis-dev usr/bin/orbylis-toolbox-enter; do
    bash -n "$root/$f" || fail "$f has a syntax error"
    [ -x "$root/$f" ] || fail "$f is not executable"
done
for f in etc/profile.d/orbylis-mise.sh etc/profile.d/orbylis-dev-shell.sh; do bash -n "$root/$f" || fail "$f has a syntax error"; done

# The development CA vouches for localhost names and nothing else: an administrator's program can read its key
(
    ca=$(mktemp -d)
    trap 'rm -rf "$ca"' EXIT
    "$root/usr/libexec/orbylis-mkcert-ca" --make "$ca" || fail "orbylis-mkcert-ca --make"
    openssl req -newkey rsa:2048 -nodes -subj /CN=leaf -keyout "$ca/leaf.key" -out "$ca/leaf.csr" 2>/dev/null
    signed_for() {
        printf 'subjectAltName=%s\nextendedKeyUsage=serverAuth\n' "$1" > "$ca/ext"
        openssl x509 -req -in "$ca/leaf.csr" -CA "$ca/rootCA.pem" -CAkey "$ca/rootCA-key.pem" -CAcreateserial \
            -days 30 -extfile "$ca/ext" -out "$ca/leaf.pem" 2>/dev/null
        openssl verify -purpose sslserver -CAfile "$ca/rootCA.pem" "$ca/leaf.pem" >/dev/null 2>&1
    }
    signed_for 'DNS:localhost,DNS:*.localhost' || fail "the CA must vouch for localhost names"
    for other in DNS:google.com DNS:localhost.example.com DNS:app.test IP:127.0.0.1 IP:::1 DNS:localhost,DNS:google.com; do
        ! signed_for "$other" || fail "the CA must not vouch for $other"
    done
) || exit 1

# orbylis-toolbox-enter always enters the standard toolbox, whatever other containers exist
(
    stub=$(mktemp -d)
    trap 'rm -rf "$stub"' EXIT
    cat >"$stub/toolbox" <<'STUB'
#!/bin/sh
echo "$*" >>"$STUB_LOG"
case "$*" in *create*) exit "${STUB_CREATE_STATUS:-0}" ;; esac
STUB
    cat >"$stub/podman" <<'STUB'
#!/bin/sh
[ "$*" = "container exists $STUB_CONTAINER" ]
STUB
    printf '#!/bin/sh\necho 45\n' >"$stub/rpm"
    chmod +x "$stub/toolbox" "$stub/podman" "$stub/rpm"
    release=$(. /usr/lib/os-release 2>/dev/null; printf %s "${BASE_VERSION_ID:-}")
    name="fedora-toolbox-${release:-45}"
    enter() { : >"$stub/log"; STUB_LOG="$stub/log" PATH="$stub:$PATH" "$root/usr/bin/orbylis-toolbox-enter" --no-dev-packages </dev/null >"$stub/out" 2>&1; }

    STUB_CONTAINER=$name enter || fail "orbylis-toolbox-enter with the standard toolbox"
    [ "$(cat "$stub/log")" = "enter --container $name" ] || fail "orbylis-toolbox-enter must only enter $name: $(cat "$stub/log")"

    STUB_CONTAINER=other enter || fail "orbylis-toolbox-enter with only other containers"
    grep -q "create .* $name\$" "$stub/log" || fail "orbylis-toolbox-enter must create $name"
    [ "$(tail -n 1 "$stub/log")" = "enter --container $name" ] || fail "orbylis-toolbox-enter must enter $name after creating it"

    status=0
    STUB_CONTAINER=other STUB_CREATE_STATUS=7 enter || status=$?
    [ "$status" = 7 ] || fail "orbylis-toolbox-enter must pass on a failed create, got $status"
    grep -q 'Could not create the toolbox' "$stub/out" || fail "orbylis-toolbox-enter must report a failed create"
    ! grep -q '^enter' "$stub/log" || fail "orbylis-toolbox-enter must not enter after a failed create"
) || exit 1

# mise forwarding list: well formed, unique commands
list="$root/usr/share/orbylis/mise-tools.list"
bad=$(grep -vE '^\s*(#|$)|^[A-Za-z0-9._+-]+ [a-z0-9._-]+$' "$list" || true)
[ -z "$bad" ] || fail "mise-tools.list malformed: $bad"
dups=$(grep -vE '^\s*(#|$)' "$list" | awk '{print $1}' | sort | uniq -d)
[ -z "$dups" ] || fail "mise-tools.list duplicate commands: $dups"
[ "$(grep -vcE '^\s*(#|$)' "$list")" -ge 30 ] || fail "mise-tools.list should list about 30 commands"
grep -q '^dotnet dotnet$' "$list" || fail "dotnet must be forwarded to mise"
grep -qx 'aws aws-cli' "$list" || fail "aws must be forwarded to mise"
grep -qx 'az azure-cli' "$list" || fail "az must be forwarded to mise"

# Coding agents: the shell offers to install them (orbylis-agent --offer) instead of installing on the spot
agents="$root/usr/share/orbylis/agent-commands.list"
bad=$(grep -vE '^\s*(#|$)|^[a-z0-9]+ +[a-z0-9]+ +[A-Za-z0-9:@/._-]+$' "$agents" || true)
[ -z "$bad" ] || fail "agent-commands.list malformed: $bad"
[ "$(grep -vcE '^\s*(#|$)' "$agents")" = 8 ] || fail "agent-commands.list should list the eight coding agents"
for c in $(grep -vE '^\s*(#|$)' "$agents" | awk '{print $1}'); do
    ! grep -q "^$c " "$list" || fail "$c is in both mise-tools.list and agent-commands.list"
done
t=$(mktemp -d); trap 'rm -rf $t' EXIT
mkdir -p $t/bin $t/share
cp "$agents" $t/share/agent-commands.list
# The handler with stand-ins for orbylis-agent and mise: the agent's own tool is run through mise after it is offered
cat > $t/bin/orbylis-agent <<'AGENT'
#!/bin/bash
echo "orbylis-agent $*" >> "$T/log"
[ -n "$OFFER_STATUS" ] && exit $OFFER_STATUS
exit 0
AGENT
cat > $t/bin/mise <<'MISE'
#!/bin/bash
echo "mise $*" >> "$T/log"
exit 0
MISE
chmod +x $t/bin/*
sed "s#/usr/share/orbylis/#$t/share/#g" "$root/etc/profile.d/orbylis-mise.sh" > $t/profile.sh
run() { T=$t PATH=$t/bin:/usr/bin:/bin OFFER_STATUS=$2 bash --norc -i -c ". $t/profile.sh; $1" 2>&1; }
: > $t/log; run 'gemini --version' 0 >/dev/null
grep -qx 'orbylis-agent --offer --agent gemini' $t/log || fail "gemini was not offered: $(cat $t/log)"
grep -qx 'mise x npm:@google/gemini-cli -- gemini --version' $t/log || fail "gemini did not run through mise after the offer: $(cat $t/log)"
: > $t/log; out=$(run 'claude' 127) || true; echo "$out" | grep -q 'claude: command not found' || fail "AI off should look like a missing command: $out"
! grep -q 'mise x' $t/log || fail "ran an agent that was refused"
: > $t/log; run 'codex' 1 >/dev/null || true; ! grep -q 'mise x' $t/log || fail "ran an agent the person declined"
: > $t/log; ORBYLIS_NO_MISE_FALLBACK=1 run 'goose' 0 >/dev/null || true; ! grep -q 'orbylis-agent' $t/log || fail "offered although the fallback is disabled"
# Optional: every tool exists in mise's registry
if command -v mise >/dev/null 2>&1; then
    for t in $(grep -vE '^\s*(#|$)' "$list" | awk '{print $2}' | sort -u); do
        mise registry "$t" >/dev/null 2>&1 || fail "mise has no registry entry for $t"
    done
else
    echo "skip registry check (no mise)"
fi

# The command_not_found handler forwards known commands and leaves unknown ones alone (stub mise)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/mise" <<'STUB'
#!/bin/sh
case "$1" in
    current) [ -z "${STUB_PINNED:-}" ] || echo 1.0; exit 0 ;;
    activate) exit 0 ;;
    use) shift; echo "mise-use $*"; exit 0 ;;
    x) shift; echo "mise-x $*"; exit 0 ;;
esac
STUB
chmod +x "$tmp/mise"
out=$(PATH="$tmp:$PATH" bash --norc -i -c ". '$root/etc/profile.d/orbylis-mise.sh'; _orbylis_mise_tool_for() { awk -v c=\"\$1\" '\$1 !~ /^#/ && \$1 == c { print \$2; exit }' '$list'; }; npm --version" 2>&1 | tail -1)
[ "$out" = "mise-x node -- npm --version" ] || fail "npm was not forwarded to mise (got: $out)"
# With no version named, the tool is made the default; with one named (a project's), the user's config is left alone
forward() { PATH="$tmp:$PATH" bash --norc -i -c ". '$root/etc/profile.d/orbylis-mise.sh'; _orbylis_mise_tool_for() { echo node; }; npm --version" 2>&1; }
forward | grep -qx 'mise-use --global node@latest' || fail "an unpinned tool must become the default"
! STUB_PINNED=1 forward | grep -q mise-use || fail "a pinned tool must not change the global config"
out=$(PATH="$tmp:$PATH" bash --norc -i -c ". '$root/etc/profile.d/orbylis-mise.sh'; _orbylis_mise_tool_for() { awk -v c=\"\$1\" '\$1 !~ /^#/ && \$1 == c { print \$2; exit }' '$list'; }; definitely-not-a-command" 2>&1 | tail -1 || true)
case "$out" in *"definitely-not-a-command"*"not found"*) ;; *) fail "unknown command should still be 'not found' (got: $out)" ;; esac

# az: mise needs uv to install it, so uv is set up first, unless a working uv is already there
az_run() { PATH="$tmp:/usr/bin:/bin" bash --norc -i -c ". '$root/etc/profile.d/orbylis-mise.sh'; _orbylis_mise_tool_for() { echo azure-cli; }; az --version" 2>&1; }
if [ ! -x /usr/bin/az ] && [ ! -x /usr/bin/uv ]; then
    out=$(az_run | grep '^mise-' | tr '\n' '|')
    [ "$out" = "mise-use --global uv@latest|mise-use --global azure-cli@latest|mise-x azure-cli -- az --version|" ] || fail "az must set up uv first (got: $out)"
    printf '#!/bin/sh\nexit 0\n' > "$tmp/uv"; chmod +x "$tmp/uv"
    ! az_run | grep -q 'uv@latest' || fail "a working uv must be left alone"
    rm -f "$tmp/uv"
else
    echo "skip az forwarding check (az or uv installed here)"
fi

# mup updates every mise tool without the delay mise gives new releases
out=$(PATH="$tmp:$PATH" bash --norc -i -c ". '$root/etc/profile.d/orbylis-mise.sh'; alias mup" 2>&1 | tail -1)
[ "$out" = "alias mup='MISE_MINIMUM_RELEASE_AGE=0 mise up'" ] || fail "mup alias missing or wrong (got: $out)"

# orbylis-dev: help works and rejects unknown commands
bash "$root/usr/bin/orbylis-dev" help | grep -q doctor || fail "orbylis-dev help"
# orbylis-dev signers: adds the user's own key once and points git at the file
signers_home=$(mktemp -d)
mkdir -p "$signers_home/.ssh"
ssh-keygen -q -t ed25519 -N "" -C test -f "$signers_home/.ssh/id_ed25519"
HOME=$signers_home GIT_CONFIG_GLOBAL="$signers_home/gitconfig" git config --global user.email dev@example.com
for _ in 1 2; do HOME=$signers_home GIT_CONFIG_GLOBAL="$signers_home/gitconfig" bash "$root/usr/bin/orbylis-dev" signers >/dev/null || fail "orbylis-dev signers failed"; done
[ "$(wc -l < "$signers_home/.ssh/allowed_signers")" = 1 ] || fail "orbylis-dev signers must be idempotent"
grep -q '^dev@example.com ssh-ed25519 ' "$signers_home/.ssh/allowed_signers" || fail "orbylis-dev signers entry format"
[ "$(HOME=$signers_home GIT_CONFIG_GLOBAL="$signers_home/gitconfig" git config --global gpg.ssh.allowedSignersFile)" = "$signers_home/.ssh/allowed_signers" ] || fail "orbylis-dev signers must set gpg.ssh.allowedSignersFile"
rm -rf "$signers_home"
# Azure Repos: oo7 for everything, Git Credential Manager alone for dev.azure.com, told the organization by the path
sys() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM="$root/etc/gitconfig" git config --system "$@"; }
[ "$(sys --get-all credential.helper)" = oo7 ] || fail "the general credential helper must be oo7"
[ "$(sys --get-all credential.https://dev.azure.com.helper | paste -sd,)" = ",manager" ] || fail "dev.azure.com must reset the helpers and use manager"
[ "$(sys --get credential.https://dev.azure.com.useHttpPath)" = true ] || fail "dev.azure.com needs useHttpPath"
[ "$(sys --get credential.credentialStore)" = secretservice ] || fail "GCM must use the Secret Service"
# orbylis-dev azure: binds the account, signs in, and replaces the URL rewrites of earlier releases (stub GCM and helper)
az_home=$(mktemp -d); mkdir -p "$az_home/bin"
cat > "$az_home/bin/git-credential-manager" <<'STUB'
#!/bin/sh
case "$1 $2" in
    "azure-repos bind") git config --global "credential.azrepos:org/$3.username" "$4" ;;
    "azure-repos list") git config --global --get-regexp '^credential\.azrepos' ;;
esac
STUB
chmod +x "$az_home/bin/git-credential-manager"
cat > "$az_home/gitconfig" <<'AZCFG'
[credential]
	helper = "!f() { test \"$1\" = get && printf 'username=u\\npassword=tok\\n'; test \"$1\" = store && cat >> $HOME/stored; }; f"
	useHttpPath = true
[url "https://old%40contoso.com@dev.azure.com/contoso/"]
	insteadOf = https://dev.azure.com/contoso/
[url "https://fabrikam@dev.azure.com/fabrikam/"]
	insteadOf = https://dev.azure.com/fabrikam/
[url "git@example.com:"]
	insteadOf = https://example.com/
AZCFG
azdev() { PATH="$az_home/bin:$PATH" HOME="$az_home" GIT_CONFIG_GLOBAL="$az_home/gitconfig" GIT_CONFIG_SYSTEM=/dev/null bash "$root/usr/bin/orbylis-dev" "$@"; }
azdev azure contoso >/dev/null || fail "orbylis-dev azure <org>"
grep -q 'username = old@contoso.com' "$az_home/gitconfig" || fail "orbylis-dev azure must keep the account of an old rewrite"
azdev azure fabrikam bob@example.com >/dev/null || fail "orbylis-dev azure <org> <account>"
! grep -q '@dev.azure.com' "$az_home/gitconfig" || fail "orbylis-dev azure must remove the old rewrites"
grep -q 'insteadOf = https://example.com/' "$az_home/gitconfig" || fail "orbylis-dev azure must leave other rewrites alone"
azdev azure | grep -q 'org/fabrikam.username bob@example.com' || fail "orbylis-dev azure list: $(azdev azure)"
grep -q '^path=fabrikam$' "$az_home/stored" || fail "orbylis-dev azure must sign in to the organization"
! azdev azure 'bad org' >/dev/null 2>&1 || fail "orbylis-dev azure must reject odd organization names"
! azdev azure contoso 'not-an-email' >/dev/null 2>&1 || fail "orbylis-dev azure must reject a non-email account"
rm -rf "$az_home"
# orbylis-dev sdk: one command for the SDK and Platform of this release plus Flatpak Builder (stub flatpak)
printf 'VERSION_ID=99.0\n' > "$tmp/os-release"
printf '#!/bin/sh\necho "$*"\n' > "$tmp/flatpak"; chmod +x "$tmp/flatpak"
out=$(PATH="$tmp:$PATH" ORBYLIS_OS_RELEASE="$tmp/os-release" bash "$root/usr/bin/orbylis-dev" sdk -y) || fail "orbylis-dev sdk"
case "$out" in
    "install --system --or-update -y orbylis org.orbylis.Sdk//99.0 org.orbylis.Platform//99.0 org.flatpak.Builder//stable"*) ;;
    *) fail "orbylis-dev sdk ran: $out" ;;
esac
printf '#!/bin/sh\nexit 1\n' > "$tmp/flatpak"
! PATH="$tmp:$PATH" ORBYLIS_OS_RELEASE="$tmp/os-release" bash "$root/usr/bin/orbylis-dev" sdk >/dev/null 2>&1 || fail "orbylis-dev sdk must report a failed install"
rm -f "$tmp/flatpak"
bash "$root/usr/bin/orbylis-dev" help | grep -q 'orbylis-dev vm' || fail "orbylis-dev help must list every command"
! bash "$root/usr/bin/orbylis-dev" bogus 2>/dev/null || fail "orbylis-dev must reject unknown commands"

# orbylis-vm: create/run build the expected QEMU command line (stub qemu-img, dry run)
for f in usr/bin/orbylis-vm; do bash -n "$root/$f" || fail "$f syntax"; done
mkdir -p "$tmp/ovmf" "$tmp/bin"; : > "$tmp/ovmf/OVMF_VARS.fd"; : > "$tmp/ovmf/OVMF_CODE.fd"; : > "$tmp/ovmf/OVMF_VARS.secboot.fd"
printf '#!/bin/sh\n: > "$4"\n' > "$tmp/bin/qemu-img"; chmod +x "$tmp/bin/qemu-img"
for b in qemu-system-x86_64 swtpm; do printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/$b"; chmod +x "$tmp/bin/$b"; done
vm() { PATH="$tmp/bin:$PATH" ORBYLIS_VM_DIR="$tmp/vms" ORBYLIS_OVMF_DIR="$tmp/ovmf" bash "$root/usr/bin/orbylis-vm" "$@"; }
vm create t1 --mem 2G --cpus 2 --secureboot >/dev/null || fail "orbylis-vm create"
[ -e "$tmp/vms/t1/disk.qcow2" ] && [ -e "$tmp/vms/t1/vars.fd" ] || fail "orbylis-vm create did not make disk and vars"
cmd=$(ORBYLIS_VM_DRYRUN=1 vm run t1 --headless) || fail "orbylis-vm run dry run"
for want in qemu-system-x86_64 'q35,accel=' 'OVMF_CODE.secboot.fd' tpm-crb 'hostfwd=tcp:127.0.0.1:2222-:22' 'virtio-vga' ; do
    case "$cmd" in *"$want"*) ;; *) fail "qemu command lacks '$want': $cmd" ;; esac
done
vm list | grep -q '^t1 ' || fail "orbylis-vm list"
vm delete t1 >/dev/null && [ ! -e "$tmp/vms/t1" ] || fail "orbylis-vm delete"
! vm create 'bad name' 2>/dev/null || fail "orbylis-vm must reject odd names"
grep -qE 'qemu-system-x86[[:space:]]' "$cf" && grep -qE 'qemu-img' "$cf" && grep -qE 'swtpm' "$cf" || fail "Containerfile lacks the QEMU runtime packages"
[ -s "$root/etc/modules-load.d/vhost-net.conf" ] || fail "vhost_net module config missing"

"$here/test-default-packages.sh" >/dev/null || fail "test-default-packages.sh"
echo PASS
