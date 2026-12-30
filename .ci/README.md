# Package pipeline

`.github/workflows/build.yml` builds phyOS packages in a clean Arch Linux
container and publishes them to `r0-zero/phyOS-repo`, so a machine only needs
`sudo pacman -Syu`.

## When a package is built

- A PKGBUILD directory changed in a push to master. If its version equals the
  published one, it was already built by hand and is skipped.
- A tracked source moved: the PKGBUILD's git source is an `r0-zero`
  repository (in `source=()` or a `git clone` in `prepare()`), and its branch
  head differs from the commit in `.ci/heads`. Checked every 30 minutes.
- Run the workflow by hand with a list of directories to force a rebuild.

A tracked source with no line in `.ci/heads` is recorded on the next run
without a rebuild, so turning the pipeline on rebuilds nothing.

Anything in `.ci/exclude` and everything under `OLD/` is never built or
tracked. Private repositories (ardai, ardai-learn, ardai-sync, dotfiles-priv)
are listed there; they also have no PKGBUILD here, and the pipeline holds no
credential that could read them.

## pkgrel

The new package must be newer than the published one, or pacman ignores it.
If the PKGBUILD's version is already newer, it is used as is. Otherwise pkgrel
becomes the published pkgrel plus one, keeping zero padding (`07` -> `08`).
A PKGBUILD whose pkgver is lower than the published one is skipped with a
warning. Publish checks every built file against the database once more, so
an old build can never overwrite a newer package. After publishing, CI commits
the new pkgrel and source heads back to master here.

## Jobs

1. `plan` reads the published database from phyOS-repo master and decides
   what to build (`.ci/plan.sh`).
2. `build` runs one job per package (`.ci/build.sh`): `makepkg -s`, so
   `check()` (tests) must pass. No signing key is present in this job, because
   it runs the source repositories' own build scripts.
3. `publish` signs the packages and the database (`.ci/publish.sh`), pushes
   phyOS-repo over SSH with a deploy key, records pkgrel and heads here, and
   waits until GitHub Pages serves the new database.

## Set up by hand

1. Signing key (see the options in the pull request or chat; a dedicated CI
   key is recommended):
   - `gpg --quick-gen-key "phyOS CI <...>" ed25519 sign 2y`
   - add its public key to `SERV/phyOS-keyring-20240603/phyOS.gpg` and its
     fingerprint to `phyOS-trusted`, bump the keyring package, build and sign
     it on the PC as today, install it everywhere;
   - secrets here: `PHYOS_CI_SIGNING_KEY` (`gpg --armor --export-secret-keys
     FPR`) and `PHYOS_CI_SIGNING_FPR`.
2. Deploy key: `ssh-keygen -t ed25519 -f phyos-repo-ci -N ""`; add
   `phyos-repo-ci.pub` to phyOS-repo > Settings > Deploy keys with write
   access; put the private key in the secret `PHYOS_REPO_DEPLOY_KEY` here.
3. Here: Settings > Actions > General > Workflow permissions may stay
   read-only; the publish job asks for `contents: write` itself.
4. phyOS-repo: Settings > Pages > Source: GitHub Actions, then merge its
   `phyos/pages-deploy` branch.
5. Optional: add required reviewers to the `phyos-repo` environment if every
   publish should wait for a click.
