# github-release — archive-to-GitHub publisher

A small Zig CLI for importing a compressed source archive into a new GitHub repository.

## Command

```sh
export GITHUB_TOKEN='YOUR_GITHUB_TOKEN'
github-release repo import ./project.tar.gz project-name --private
```

Supported archive suffixes: `.tar.gz`, `.tgz`, `.tar`.

The program extracts the archive locally, initializes a Git repository, commits the extracted files, creates a GitHub repository through the REST API, configures `origin`, and pushes `main`. The archive itself is not pushed.

## Requirements

- Zig 0.17.1
- Git
- GNU tar
- curl
- A GitHub token with permission to create repositories and push to them

## Build

```sh
zig build -Doptimize=ReleaseFast
```

Executable: `zig-out/bin/github-release`

## Important implementation status

This source package is a rewrite draft. It has **not** been compiled or tested against Zig 0.17.1 in this environment. In particular, the Zig 0.17.1 process/init and filesystem APIs must be checked on the target Termux installation before treating this as a release. The push credential helper also requires a follow-up hardening pass before use with valuable credentials. Do not use it with a production token until verified.

The extraction directory is retained at `.github-release-REPOSITORY/source` for inspection.
