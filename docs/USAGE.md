# GitHub Release Manager — User Guide

## 1. Introduction

GitHub Release Manager is a command-line tool for creating GitHub repositories and publishing downloadable files through GitHub Releases.

It runs in Termux and uses the GitHub REST API through curl.

## 2. First-time installation

Install curl:

    pkg install curl

Build the program:

    cd ~/github-release
    zig build -Doptimize=ReleaseFast

Install it:

    install -Dm700 zig-out/bin/github-release "$PREFIX/bin/github-release"

Check that it works:

    github-release help

## 3. Configure your GitHub token

Generate a fine-grained personal access token:

https://github.com/settings/personal-access-tokens/new

Configure the token with access to the repositories you intend to manage.

For existing repositories, grant:
- Contents: Read and write
- Metadata: Read-only

For creating repositories, grant the additional repository administration or repository creation permission required by GitHub.

Create the configuration directory:

    mkdir -p ~/.config/github-release
    chmod 700 ~/.config/github-release

Create the token file:

    cat > ~/.config/github-release/.env <<'TOKEN'
    GITHUB_TOKEN=YOUR_TOKEN_HERE
    TOKEN

Set restrictive permissions:

    chmod 600 ~/.config/github-release/.env

Test authentication:

    github-release auth

Expected response:

    Authenticated as YOUR_USERNAME

Never share your token or upload the `.env` file.

## 4. Create repositories

Create a public repository:

    github-release repo create my-project

Create a private repository:

    github-release repo create my-project --private

The application prints the repository URL after successful creation.

## 5. Publish a release

A release consists of a GitHub repository, a tag, a title, and one or more downloadable assets.

Example:

    github-release release create YOUR_USERNAME/my-project v1.0.0 ~/my-project.tar.gz

Use a custom title:

    github-release release create YOUR_USERNAME/my-project v1.0.0 ~/my-project.tar.gz --name "My Project 1.0.0"

After a successful upload, the program displays the browser download URL.

It also attempts to copy the URL using Termux clipboard support.

## 6. List releases

    github-release release list YOUR_USERNAME/my-project

This displays the release information returned by GitHub.

## 7. Delete a release

    github-release release delete YOUR_USERNAME/my-project v1.0.0

This deletes the release record. It does not necessarily delete the associated Git tag.

## 8. Verify a download URL

    github-release verify "https://github.com/YOUR_USERNAME/my-project/releases/download/v1.0.0/my-project.tar.gz"

The program makes an HTTP request and displays response headers.

## 9. Clipboard support

The application uses:

    termux-clipboard-set

Install Termux:API if needed:

    pkg install termux-api

The Termux:API Android application may also be required.

## 10. Complete publishing example

Create a repository:

    github-release repo create zig-document-pdf-share

Publish the archive:

    github-release release create YOUR_USERNAME/zig-document-pdf-share v1.0.0 ~/share/zig-document-pdf.tar.gz --name "Zig Document PDF 1.0.0"

List published releases:

    github-release release list YOUR_USERNAME/zig-document-pdf-share

Verify the download URL:

    github-release verify "PASTE_RELEASE_DOWNLOAD_URL"

## 11. Troubleshooting

### Authentication failure

Check the token, expiration, repository permissions, and `.env` path.

### HTTP 403

The token may lack permission for the requested operation.

### HTTP 404

Check the repository owner, repository name, and release tag.

### Upload failure

Check:
- The source file exists.
- The file is readable.
- Network connectivity is available.
- The asset filename is not already present in the release.

### Clipboard failure

Check that `termux-clipboard-set` is installed.

## 12. Important notes

- Public release assets can be downloaded without GitHub authentication.
- Private repository assets require appropriate access.
- A successful upload does not guarantee access from every external network.
- URL verification checks HTTP response headers; it does not calculate a file checksum.
