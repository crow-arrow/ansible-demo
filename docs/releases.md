# Releases

[release-please](https://github.com/googleapis/release-please) reads the commits on `main` and
keeps one pull request open with the next version and its part of `CHANGELOG.md`. The merge of
that pull request makes the tag and the GitHub release.

## Titles of pull requests

A pull request is merged with squash and its title becomes the commit, so the check `pr-title`
accepts only titles in the form of [Conventional Commits](https://www.conventionalcommits.org):
`type(scope): summary`. The scope is optional.

| Type | Use it for | New version | In the changelog |
|---|---|---|---|
| `feat` | a new function | 1.x.0 | yes |
| `fix` | a repaired fault | 1.0.x | yes |
| `deps` | a new version of a program or image that a role installs | 1.0.x | yes |
| `perf`, `revert` | a faster or a reverted change | 1.0.x | yes |
| `docs`, `refactor`, `test`, `build`, `ci`, `chore` | everything that does not change a host | none | no |

Renovate writes `deps:` for the roles and `chore(deps):` for the tools of this repository.

## Breaking changes

A change is breaking when the owner of a host has to do something by hand besides running the
playbook, for example upgrade a database or rename a variable. Its version is the next x.0.0.

1. Put `!` before the colon of the title: `deps(immich)!: update Immich to v4`.
2. In the squash dialog write what to do into the body of the commit. The changelog shows it:

   ```text
   BREAKING CHANGE: PostgreSQL 14 needs one run with the upgrade image, see docs/setup.md.
   ```

## Settings on GitHub

- A GitHub App with write access to contents, issues and pull requests, installed only on this
  repository. Its client ID is the variable `RELEASE_APP_CLIENT_ID`, its private key the
  secret `RELEASE_APP_PRIVATE_KEY`. With the default token of GitHub Actions the required
  checks do not start on the release pull request.
- `googleapis/release-please-action@*` in the list of allowed actions.
- Only squash merges, with the pull request title as the message and no description.
- `pr-title` as a required check of `main`.
