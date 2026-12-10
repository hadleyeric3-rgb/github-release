# Authentication and Security

## Token generation

GitHub fine-grained token creation:

https://github.com/settings/personal-access-tokens/new

## Recommended permissions

For existing repositories:

- Contents: Read and write
- Metadata: Read-only

For repository creation, configure the additional repository administration or repository creation permission required by GitHub.

Select the repositories the token is allowed to access.

## Configuration location

    ~/.config/github-release/.env

Expected format:

    GITHUB_TOKEN=YOUR_TOKEN_HERE

## Secure setup

    mkdir -p ~/.config/github-release
    chmod 700 ~/.config/github-release

Create the file:

    cat > ~/.config/github-release/.env <<'TOKEN'
    GITHUB_TOKEN=YOUR_TOKEN_HERE
    TOKEN

Protect it:

    chmod 600 ~/.config/github-release/.env

## Test authentication

    github-release auth

## Security recommendations

1. Never commit `.env` to a repository.
2. Never upload `.env` as a release asset.
3. Never share your personal access token.
4. Revoke tokens that become exposed.
5. Use the minimum permissions necessary.
6. Review token expiration and repository access periodically.
