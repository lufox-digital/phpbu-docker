<!-- SPDX-License-Identifier: MIT -->
# AGENTS.md

This repository builds two container images of phpbu, the PHP Backup Utility:
`minimal` and `full`. Setup, build and lint commands are in
[CONTRIBUTING.md](CONTRIBUTING.md), usage is in [README.md](README.md).

## A merge can publish a release

A merge into `main` that changes the image publishes a release as soon as its
build ends. Nobody approves it again. If another merge follows before that, the
run of the later merge publishes one release for both.
[plan-release.sh](.github/scripts/plan-release.sh) decides about the release:

- It reads the commits since the last release that changed `Dockerfile`, `app/`
  or `docker-bake.hcl`. The title of the pull request and the merge commit do
  not count.
- Commits of the types `docs`, `ci`, `test` and `style` do not count either. If
  no other commit is left, there is no release.
- A commit marked as breaking (`feat!:` or a line `BREAKING CHANGE: …`) raises
  the major version, `feat` the minor version, every other type the patch
  version. The highest one wins.

What follows from this:

1. Choose the type of every commit for its effect on users of the image. The
   subject lines appear in the release notes.
2. CI writes the release notes itself. Before you merge a `feat` or a breaking
   change, prepare a text for users. When the release is published, put this
   text in front of the generated notes: `gh release edit <tag> --notes-file <file>`
   with both parts in the file.
3. Do not create a version tag by hand.

## Tests

- `tests/` holds end-to-end tests of a built image. Run one with
  `tests/mongodb-dump.sh phpbu:ci` after `docker buildx bake ci`.
  `tests/sftp-sync.sh` needs the full image: `docker buildx bake ci-full`, then
  `tests/sftp-sync.sh phpbu:ci-full`.
- When you add a tool to the image, add a test and call it in a step of the job
  `smoke-test` in [test.yml](.github/workflows/test.yml), with the image
  `phpbu:${{ matrix.variant }}`. If the tool is only in the full image, use
  `phpbu:ci-full` and add `if: matrix.variant == 'ci-full'` to the step. CI runs
  only the scripts named there.
- `tests/plan-release.sh` tests the release script. Run and extend it when you
  change `plan-release.sh`. Its check `release planner` does not block a merge, so
  read its result yourself.

## Changelog

Add no entries to `CHANGELOG.md`. It covers only the time before v1.0.0; the
changes of a release are on its GitHub page.
