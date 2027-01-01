# Keys that sign Orbylis Desktop

`/etc/containers/policy.json` refuses an `os-image` that neither of these signed:

- `orbylis-os.pub`: the primary key, its private half is the CI secret `COSIGN_PRIVATE_KEY`.
- `orbylis-os-backup.pub`: the backup key, its private half is kept offline. To rotate, sign with it.

The image build fails while either is missing.

## AI model signing key

- `orbylis-models.pub`: `policy.json` refuses a model from `ghcr.io/orbylis/models` that this key did not sign. It is a
  copy of `keys/orbylis-models.pub` in `orbylis/orbylis-model-mirror`, whose CI secret `SIGNING_KEY` is the private half.
  There is no backup key: to rotate, ship an image that trusts both keys before the mirror signs with the new one.

## Package signing key

- `orbylis-packages.gpg`: the public key that signs every RPM and the repodata of `orbylis-repo` (the Orbylis Pantheon
  packages). The image build reads it from this checkout (`ci/write-orbylis-repo.sh`) and builds with `gpgcheck=1` and
  `repo_gpgcheck=1`, so an unsigned or foreign package fails the build. Its private half is the CI secret
  `RPM_SIGNING_KEY` of `orbylis/packages` (signing subkey only). See `docs/adr/0034-signed-packages.md`.
