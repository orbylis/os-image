#!/bin/bash
# The shipped signature policy against a throwaway registry: what an installed system accepts and refuses.
# Needs podman and jq. Keys are made for the run; the shipped policy is used with the repository name and key paths
# pointed at the test's. skopeo runs from a container, not from the host: installed systems have a current one, which
# reads "keyPaths"; Ubuntu 24.04's (1.13) does not, and cannot open podman's storage on GitHub's runners either.
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
name="orbylis-policy-test-$$"
trap 'podman rm -f "$name" >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
skopeo() {
    podman run --rm --network host --security-opt label=disable --user 0 -v "$tmp:$tmp" --entrypoint skopeo \
        "${SKOPEO_IMAGE:-quay.io/skopeo/stable:latest}" "$@"
}

podman run -d --rm --name "$name" -p 127.0.0.1::5000 docker.io/library/registry:2 >/dev/null
reg="localhost:$(podman port "$name" 5000/tcp | head -n1 | sed 's/.*://')"
for _ in $(seq 50); do curl -fsS "http://$reg/v2/" >/dev/null 2>&1 && break; sleep 0.2; done

echo pass > "$tmp/pass"
for k in primary backup stranger models; do
    skopeo generate-sigstore-key --output-prefix "$tmp/$k" --passphrase-file "$tmp/pass" >/dev/null
done

mkdir "$tmp/registries.d" "$tmp/push.d"
# Pushing stores signatures everywhere; pulling reads them only where the shipped configuration says to
printf 'docker:\n  %s:\n    use-sigstore-attachments: true\n' "$reg" > "$tmp/push.d/push.yaml"
# The shipped registries.d entries, pointed at the test registry: without one, a repository's signatures are not read
sed -e "s|ghcr.io/orbylis/|$reg/|" "$root/rootfs/etc/containers/registries.d/orbylis.yaml" > "$tmp/registries.d/test.yaml"
jq --arg repo "$reg/os-image" --arg a "$tmp/primary.pub" --arg b "$tmp/backup.pub" \
    --arg models "$reg/models" --arg m "$tmp/models.pub" '
    .transports.docker as $d
    | .transports.docker[$repo] = ($d["ghcr.io/orbylis/os-image"] | .[0].keyPaths = [$a, $b])
    | del(.transports.docker["ghcr.io/orbylis/os-image"])
    | if $d["ghcr.io/orbylis/models"] then
        .transports.docker[$models] = ($d["ghcr.io/orbylis/models"] | .[0].keyPath = $m)
        | del(.transports.docker["ghcr.io/orbylis/models"])
      else . end
' "$root/rootfs/etc/containers/policy.json" > "$tmp/policy.json"

# push <repository:tag> [signing key]: a small image of its own, so each has its own digest
push() {
    mkdir -p "$tmp/ctx"
    echo "$1" > "$tmp/ctx/content"
    printf 'FROM scratch\nCOPY content /\n' > "$tmp/ctx/Containerfile"
    podman build -q -t "localhost/$name-img" "$tmp/ctx" >/dev/null
    rm -f "${tmp:?}/img.tar"
    podman save -q --format oci-archive -o "$tmp/img.tar" "localhost/$name-img"
    local sign=()
    [ -z "${2:-}" ] || sign=(--sign-by-sigstore-private-key "$tmp/$2.private" --sign-passphrase-file "$tmp/pass")
    skopeo --registries.d "$tmp/push.d" copy -q --dest-tls-verify=false "${sign[@]}" \
        "oci-archive:$tmp/img.tar" "docker://$reg/$1"
    podman rmi "localhost/$name-img" >/dev/null
}
# pull <repository:tag>: as an installed system would, under the policy
pull() {
    rm -rf "$tmp/out"
    skopeo --policy "$tmp/policy.json" --registries.d "$tmp/registries.d" copy -q --src-tls-verify=false \
        "docker://$reg/$1" "dir:$tmp/out" >/dev/null 2>"$tmp/err"
}
accepts() { pull "$1" || { cat "$tmp/err" >&2; fail "refused $2"; }; }
refuses() { if pull "$1"; then fail "accepted $2"; fi; grep -qiE 'signature|rejected' "$tmp/err" || { cat "$tmp/err" >&2; fail "$2 failed for another reason"; }; }

push os-image:primary primary
push os-image:backup backup
push os-image:unsigned
push os-image:stranger stranger
push other/app:unsigned
# Each model is a repository of its own below the mirror (ghcr.io/orbylis/models/<id>)
push models/signed:stable models
push models/unsigned:stable
push models/stranger:stable stranger
push models/os-key:stable primary
push os-image:models-key models

accepts os-image:primary "an image signed with the primary key"
accepts os-image:backup "an image signed with the backup key"
refuses os-image:unsigned "an unsigned image"
refuses os-image:stranger "an image signed with another key"
accepts other/app:unsigned "another repository's unsigned image"
accepts models/signed:stable "a model signed with the models key"
refuses models/unsigned:stable "an unsigned model"
refuses models/stranger:stable "a model signed with another key"
refuses models/os-key:stable "a model signed with the OS image key"
refuses os-image:models-key "an OS image signed with the models key"

# The shipped keys are the ones the policy names
for key in $(jq -r '.transports.docker[] | .[] | select(.type == "sigstoreSigned") | (.keyPaths // [.keyPath])[]
        | select(startswith("/usr/share/orbylis/"))' "$root/rootfs/etc/containers/policy.json"); do
    grep -q 'BEGIN PUBLIC KEY' "$root/rootfs$key" || fail "the policy names $key, which the image does not have"
done
echo "test-signature-policy: ok"
