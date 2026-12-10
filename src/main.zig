const std = @import("std");
const Allocator = std.mem.Allocator;

const Usage =
    \\github-release — archive to GitHub repository publisher
    \\
    \\Usage:
    \\  github-release repo import ARCHIVE [REPOSITORY_NAME] [--private]
    \\  github-release help
    \\
    \\Requires: git, tar, curl, and GITHUB_TOKEN.
    \\The archive is extracted locally; only extracted files are committed and pushed.
;

fn print(io: std.Io, bytes: []const u8) void {
    var buffer: [2048]u8 = undefined;
    var w = std.Io.File.stdout().writerStreaming(io, &buffer);
    w.interface.writeAll(bytes) catch return;
    w.interface.writeByte('\n') catch return;
    w.interface.flush() catch {};
}

fn run(gpa: Allocator, io: std.Io, argv: []const []const u8) !void {
    const result = try std.process.run(gpa, io, .{
        .argv = argv,
        .stdout_limit = .limited(8 * 1024 * 1024),
        .stderr_limit = .limited(8 * 1024 * 1024),
        .reserve_amount = 4096,
    });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    if (result.stdout.len > 0) print(io, result.stdout);
    if (result.stderr.len > 0) print(io, result.stderr);
    switch (result.term) {
        .exited => |code| if (code != 0) return error.ChildProcessFailed,
        else => return error.ChildProcessFailed,
    }
}

fn hasSuffix(path: []const u8, suffix: []const u8) bool {
    return std.mem.endsWith(u8, path, suffix);
}

fn safeName(name: []const u8) bool {
    if (name.len == 0 or name.len > 100) return false;
    for (name) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '.')) return false;
    }
    return !std.mem.eql(u8, name, ".") and !std.mem.eql(u8, name, "..");
}

fn importArchive(gpa: Allocator, io: std.Io, env: *std.process.Environ.Map, args: []const []const u8) !void {
    if (args.len < 1) return error.InvalidArguments;
    const archive = args[0];
    var repo_name: ?[]const u8 = null;
    var private_repo = false;
    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--private")) {
            private_repo = true;
        } else if (std.mem.eql(u8, arg, "--public")) {
            private_repo = false;
        } else if (repo_name == null) {
            repo_name = arg;
        } else return error.InvalidArguments;
    }

    const base = std.fs.path.basename(archive);
    var inferred = base;
    if (hasSuffix(inferred, ".tar.gz")) inferred = inferred[0 .. inferred.len - 7] else if (hasSuffix(inferred, ".tgz")) inferred = inferred[0 .. inferred.len - 4] else if (hasSuffix(inferred, ".tar")) inferred = inferred[0 .. inferred.len - 4] else return error.UnsupportedArchive;
    const name = repo_name orelse inferred;
    if (!safeName(name)) return error.InvalidRepositoryName;

    const token = try loadToken(gpa, io, env);
    defer gpa.free(token);

    const cwd = env.get("PWD") orelse ".";
    defer gpa.free(cwd);
    const work = try std.fmt.allocPrint(gpa, "{s}/.github-release-{s}", .{ cwd, name });
    defer gpa.free(work);
    const extracted = try std.fmt.allocPrint(gpa, "{s}/source", .{work});
    defer gpa.free(extracted);

    // Refuse to overwrite an existing work directory.
    try run(gpa, io, &.{ "mkdir", "-p", work });
    try run(gpa, io, &.{ "mkdir", extracted });
    defer {
        // Keep the extracted local repository after publishing.
    }

    // tar's --no-same-owner and --no-same-permissions avoid importing archive ownership/modes.
    // GNU tar rejects absolute and parent-traversal paths by default; additionally inspect names first.
    const listing = try std.process.run(gpa, io, .{
        .argv = &.{ "tar", "-tzf", archive },
        .stdout_limit = .limited(16 * 1024 * 1024),
        .stderr_limit = .limited(1024 * 1024),
    });
    defer gpa.free(listing.stdout);
    defer gpa.free(listing.stderr);
    if (listing.term != .exited or listing.term.exited != 0) return error.InvalidArchive;
    var names = std.mem.splitScalar(u8, listing.stdout, '\n');
    while (names.next()) |entry| {
        if (entry.len == 0) continue;
        if (std.mem.startsWith(u8, entry, "/") or std.mem.indexOf(u8, entry, "../") != null or
            std.mem.eql(u8, entry, "..") or std.mem.indexOf(u8, entry, "/..") != null)
            return error.UnsafeArchivePath;
    }

    try run(gpa, io, &.{ "tar", "-xzf", archive, "-C", extracted, "--no-same-owner", "--no-same-permissions" });

    // Flatten exactly one enclosing directory when it is the only top-level entry.
    const flatten = try std.fmt.allocPrint(gpa, "set -eu; cd \"$1\"; set -- * .[^.]*; [ \"$#\" -eq 1 ] || exit 0; [ -d \"$1\" ] || exit 0; d=\"$1\"; find \"$d\" -mindepth 1 -maxdepth 1 -exec mv -t . -- {{}} +; rmdir \"$d\"", .{});
    defer gpa.free(flatten);
    try run(gpa, io, &.{ "sh", "-c", flatten, "sh", extracted });

    const auth = try std.fmt.allocPrint(gpa, "Authorization: Bearer {s}", .{token});
    defer gpa.free(auth);

    // Identify the authenticated GitHub account.
    const user_result = try std.process.run(gpa, io, .{
        .argv = &.{ "curl", "-sS", "--fail", "--header", "Accept: application/vnd.github+json", "--header", auth, "https://api.github.com/user" },
        .stdout_limit = .limited(1024 * 1024),
        .stderr_limit = .limited(1024 * 1024),
    });
    defer gpa.free(user_result.stdout);
    defer gpa.free(user_result.stderr);
    if (user_result.term != .exited or user_result.term.exited != 0)
        return error.GitHubAuthenticationFailed;

    const user_json = try std.json.parseFromSlice(std.json.Value, gpa, user_result.stdout, .{});
    defer user_json.deinit();
    const login_value = user_json.value.object.get("login") orelse return error.InvalidGitHubResponse;
    if (login_value != .string) return error.InvalidGitHubResponse;

    const repo_api = try std.fmt.allocPrint(gpa, "https://api.github.com/repos/{s}/{s}", .{ login_value.string, name });
    defer gpa.free(repo_api);

    // Check whether the repository already exists.
    const lookup = try std.process.run(gpa, io, .{
        .argv = &.{ "curl", "-sS", "--header", "Accept: application/vnd.github+json", "--header", auth, "--write-out", "\n%{http_code}", repo_api },
        .stdout_limit = .limited(4 * 1024 * 1024),
        .stderr_limit = .limited(1024 * 1024),
    });
    defer gpa.free(lookup.stdout);
    defer gpa.free(lookup.stderr);
    if (lookup.term != .exited or lookup.term.exited != 0) return error.GitHubLookupFailed;

    const status_pos = std.mem.lastIndexOfScalar(u8, lookup.stdout, '\n') orelse return error.InvalidGitHubResponse;
    const status = std.mem.trim(u8, lookup.stdout[status_pos + 1 ..], " \r\n");
    var repo_json_text: []const u8 = lookup.stdout[0..status_pos];
    var created_new = false;

    if (std.mem.eql(u8, status, "404")) {
        const body = try std.json.Stringify.valueAlloc(gpa, .{
            .name = name,
            .private = private_repo,
            .auto_init = false,
        }, .{});
        defer gpa.free(body);

        const create_result = try std.process.run(gpa, io, .{
            .argv = &.{
                "curl",                              "--silent",                         "--show-error",  "--fail-with-body",
                "--request",                         "POST",                             "--header",      "Accept: application/vnd.github+json",
                "--header",                          "X-GitHub-Api-Version: 2022-11-28", "--header",      auth,
                "--header",                          "Content-Type: application/json",   "--data-binary", body,
                "https://api.github.com/user/repos",
            },
            .stdout_limit = .limited(4 * 1024 * 1024),
            .stderr_limit = .limited(1024 * 1024),
        });
        defer gpa.free(create_result.stdout);
        defer gpa.free(create_result.stderr);
        if (create_result.term != .exited or create_result.term.exited != 0) {
            print(io, create_result.stderr);
            print(io, create_result.stdout);
            return error.RepositoryCreationFailed;
        }
        repo_json_text = create_result.stdout;
        created_new = true;
    } else if (!std.mem.eql(u8, status, "200")) {
        print(io, lookup.stdout);
        return error.RepositoryLookupFailed;
    }

    const repo_json = try std.json.parseFromSlice(std.json.Value, gpa, repo_json_text, .{});
    defer repo_json.deinit();
    const html_value = repo_json.value.object.get("html_url") orelse return error.InvalidGitHubResponse;
    const clone_value = repo_json.value.object.get("clone_url") orelse return error.InvalidGitHubResponse;
    if (html_value != .string or clone_value != .string) return error.InvalidGitHubResponse;

    const html_url = try gpa.dupe(u8, html_value.string);
    defer gpa.free(html_url);
    const clone_url = try gpa.dupe(u8, clone_value.string);
    defer gpa.free(clone_url);

    const repo_dir = try std.fmt.allocPrint(gpa, "{s}/repository", .{work});
    defer gpa.free(repo_dir);

    // Temporary private askpass helper for GitHub authentication.
    const askpass = try std.fmt.allocPrint(
        gpa,
        "#!/bin/sh\ncase \"$1\" in\n  *Username*) printf '%s\n' 'x-access-token' ;;\n  *Password*) printf '%s\n' '{s}' ;;\n  *) printf '%s\n' '{s}' ;;\nesac\n",
        .{ token, token },
    );
    defer gpa.free(askpass);
    const askpass_path = try std.fmt.allocPrint(gpa, "{s}/askpass.sh", .{work});
    defer gpa.free(askpass_path);
    defer run(gpa, io, &.{ "rm", "-f", askpass_path }) catch {};
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = askpass_path, .data = askpass });
    try run(gpa, io, &.{ "chmod", "700", askpass_path });

    const askpass_config = try std.fmt.allocPrint(gpa, "core.askPass={s}", .{askpass_path});
    defer gpa.free(askpass_config);

    var publish_dir = extracted;
    if (created_new) {
        try run(gpa, io, &.{ "git", "-C", extracted, "init", "-b", "main" });
        try run(gpa, io, &.{ "git", "-C", extracted, "add", "-A" });
        try run(gpa, io, &.{ "git", "-C", extracted, "-c", "user.name=github-release", "-c", "user.email=github-release@localhost", "commit", "-m", "Initial import from archive" });
        try run(gpa, io, &.{ "git", "-C", extracted, "remote", "add", "origin", clone_url });
    } else {
        // Clone the existing repository with its original history and branch.
        try run(gpa, io, &.{ "git", "-c", askpass_config, "clone", clone_url, repo_dir });
        publish_dir = repo_dir;

        // Copy archive contents, excluding the source .git directory.
        const copy_script = "find \"$1\" -mindepth 1 -maxdepth 1 ! -name .git -exec cp -R -f {} \"$2\"/ \\;";
        try run(gpa, io, &.{ "sh", "-c", copy_script, "sh", extracted, repo_dir });

        try run(gpa, io, &.{ "git", "-C", publish_dir, "add", "-A" });
        const diff = try std.process.run(gpa, io, .{
            .argv = &.{ "git", "-C", publish_dir, "diff", "--cached", "--quiet" },
            .stdout_limit = .limited(1024),
            .stderr_limit = .limited(1024),
        });
        defer gpa.free(diff.stdout);
        defer gpa.free(diff.stderr);

        if (diff.term == .exited and diff.term.exited == 1) {
            try run(gpa, io, &.{ "git", "-C", publish_dir, "-c", "user.name=github-release", "-c", "user.email=github-release@localhost", "commit", "-m", "Update from archive import" });
        } else if (diff.term != .exited or diff.term.exited != 0) {
            return error.GitDiffFailed;
        }
    }

    // Normal push only; never replace remote history.
    const push = try std.process.run(gpa, io, .{
        .argv = &.{
            "git",  "-C", publish_dir, "-c",   askpass_config,
            "push", "-u", "origin",    "HEAD",
        },
        .stdout_limit = .limited(8 * 1024 * 1024),
        .stderr_limit = .limited(8 * 1024 * 1024),
    });
    defer gpa.free(push.stdout);
    defer gpa.free(push.stderr);
    if (push.stdout.len > 0) print(io, push.stdout);
    if (push.stderr.len > 0) print(io, push.stderr);

    try run(gpa, io, &.{ "rm", "-f", askpass_path });
    if (push.term != .exited or push.term.exited != 0) return error.PushFailed;

    print(io, "Published extracted source files to GitHub.");
    print(io, html_url);
    print(io, extracted);
}

pub fn main(init: std.process.Init) void {
    const gpa = init.gpa;
    const io = init.io;
    const args = init.minimal.args.toSlice(init.arena.allocator()) catch {
        print(io, "Unable to read command arguments.");
        return;
    };
    if (args.len >= 2 and std.mem.eql(u8, args[1], "auth")) {
        saveAuth(gpa, io, args[2..]) catch |err| {
            const message = std.fmt.allocPrint(gpa, "github-release: {s}", .{@errorName(err)}) catch "github-release: auth failed";
            print(io, message);
            gpa.free(message);
        };
        return;
    }
    if (args.len < 2 or std.mem.eql(u8, args[1], "help") or std.mem.eql(u8, args[1], "--help")) {
        print(io, Usage);
        return;
    }
    if (args.len < 3 or !std.mem.eql(u8, args[1], "repo") or !std.mem.eql(u8, args[2], "import")) {
        print(io, Usage);
        return;
    }
    importArchive(gpa, io, init.environ_map, args[3..]) catch |err| {
        const message = std.fmt.allocPrint(gpa, "github-release: {s}", .{@errorName(err)}) catch "github-release: failed";
        print(io, message);
        gpa.free(message);
    };
}

fn loadToken(gpa: Allocator, io: std.Io, env: *std.process.Environ.Map) ![]u8 {
    if (env.get("GITHUB_TOKEN")) |value| return try gpa.dupe(u8, value);

    const result = try std.process.run(gpa, io, .{
        .argv = &.{ "cat", ".env" },
        .stdout_limit = .limited(4096),
        .stderr_limit = .limited(1024),
    });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);

    if (result.term != .exited or result.term.exited != 0)
        return error.MissingGitHubToken;

    const contents = std.mem.trim(u8, result.stdout, " \r\n\t");
    const prefix = "GITHUB_TOKEN=";
    if (!std.mem.startsWith(u8, contents, prefix))
        return error.InvalidEnvFile;

    const token = std.mem.trim(u8, contents[prefix.len..], " \r\n\t");
    if (token.len == 0) return error.MissingGitHubToken;
    return try gpa.dupe(u8, token);
}

fn saveAuth(gpa: Allocator, io: std.Io, args: []const []const u8) !void {
    if (args.len != 1) return error.InvalidArguments;
    const token = args[0];
    if (token.len == 0 or std.mem.indexOfAny(u8, token, "\r\n") != null)
        return error.InvalidToken;

    const content = try std.fmt.allocPrint(gpa, "GITHUB_TOKEN={s}\n", .{token});
    defer gpa.free(content);

    try std.Io.Dir.cwd().writeFile(io, .{
        .sub_path = ".env",
        .data = content,
    });
    try run(gpa, io, &.{ "chmod", "600", ".env" });
    print(io, "GitHub token saved to project .env.");
}
