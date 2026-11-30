#!/usr/bin/env bash
#
# Adds a new toolchain to this repository by running code-it headless with a built-in
# prompt. The in-container agent applies a security gate, then follows how bun was
# added, adds tests, and commits.
#
# Usage:
#   ./code-it-add-toolchain.sh NAME [OPTIONS]
#
# Options:
#   --url URL         URL of the language/runtime's official documentation (optional).
#   --agent, -a NAME  Coding agent to run inside the container. Default: code-it's.
#   --runtime, -r NAME Container runtime to pass to code-it.
#   --save-dir, -s DIR Save dir to pass to code-it.
#   --image, -i NAME  Image to pass to code-it.
#   --repo DIR        Repository to add the toolchain to. Default: this script's directory.
#   --code-it PATH    code-it launcher to invoke. Default: ./code-it.sh next to this
#                     script. Mainly useful for testing.
#   --branch NAME     Branch to create. Default: add-toolchain/<name>.
#   --dry-run, -d     Print the prompt and the code-it command, and do nothing else.
#   --help, -h        Show this help message.
#
# The tool refuses to run if the repository has uncommitted changes, creates the
# branch, runs code-it headless with the prompt, and prints the branch and a diff
# summary at the end. It never commits to the current branch and never pushes.
# If code-it fails without changing anything, the branch is removed again.

set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/code-it-common.sh
. "$script_dir/lib/code-it-common.sh"

name=""
url=""
repo="$script_dir"
code_it="$script_dir/code-it.sh"
branch=""
dry_run=false
forward_args=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --url)
            ci_need_arg "$1" $#
            url="$2"
            shift 2
            ;;
        --agent|-a)
            ci_need_arg "$1" $#
            forward_args+=(--agent "$2")
            shift 2
            ;;
        --runtime|-r)
            ci_need_arg "$1" $#
            forward_args+=(--runtime "$2")
            shift 2
            ;;
        --save-dir|-s)
            ci_need_arg "$1" $#
            forward_args+=(--save-dir "$2")
            shift 2
            ;;
        --image|-i)
            ci_need_arg "$1" $#
            forward_args+=(--image "$2")
            shift 2
            ;;
        --repo)
            ci_need_arg "$1" $#
            repo="$2"
            shift 2
            ;;
        --code-it)
            ci_need_arg "$1" $#
            code_it="$2"
            shift 2
            ;;
        --branch)
            ci_need_arg "$1" $#
            branch="$2"
            shift 2
            ;;
        --dry-run|-d)
            dry_run=true
            shift
            ;;
        --help|-h)
            sed -n '2,/^$/{ s/^# \{0,1\}//; p; }' "$0"
            exit 0
            ;;
        -*)
            echo "Unknown option: $1" >&2
            echo "Run $0 --help for usage." >&2
            exit 1
            ;;
        *)
            if [[ -n "$name" ]]; then
                echo "Only one toolchain name can be given." >&2
                exit 1
            fi
            name="$1"
            shift
            ;;
    esac
done

if [[ -z "$name" ]]; then
    echo "Usage: $0 NAME [--url URL] [--dry-run]" >&2
    exit 1
fi

if [[ ! "$name" =~ ^[a-z][a-z0-9+-]*$ ]]; then
    echo "Warning: '$name' is not a valid toolchain name; use lowercase letters, digits, + and dashes." >&2
    exit 1
fi

if [[ -z "$branch" ]]; then
    branch="add-toolchain/$name"
fi

if [[ ! -d "$repo/.git" && ! -f "$repo/.git" ]]; then
    echo "Warning: '$repo' is not a git repository." >&2
    exit 1
fi
repo=$(cd "$repo" && pwd)

# Build the prompt for the in-container agent.
url_line=""
if [[ -n "$url" ]]; then
    url_line="Official documentation URL: $url"
fi
IFS= read -r -d '' prompt <<EOF || true
You are adding a new toolchain to this ContainerCodeIt repository.

Toolchain to add: $name
$url_line

Gate first. Proceed ONLY if that name is a reasonably well-known language or runtime
AND its toolchain installs securely:
- from Alpine's own repositories, or from the vendor's official HTTPS distribution,
  with checksum or signature verification where one is published;
- ships musl builds for x86_64 and aarch64, or fails the build clearly on
  unsupported architectures;
- actively maintained with security updates.
Otherwise stop, write the reason to stdout, make no changes, and exit non-zero.

If it passes the gate, follow how the existing toolchains are defined as data:
1. Add a toolchains/<name>/ definition, exactly like the existing ones. Do not edit
   the Dockerfile, code-it-build or the shared library (definitions are discovered
   from the directory), unless adding a new host package cache in step 3.
   - toolchains/<name>/install.dockerfile: a root-run, self-contained install layer
     with a "# last changed YYYY-MM-DD" cache-bust line, plus its own passwordless
     doas permit appended to /etc/doas.d/doas.conf.
   - toolchains/<name>/config: TOOLCHAIN_INSTALL=install.dockerfile,
     TOOLCHAIN_DETECT=<host command(s), colon-separated>,
     TOOLCHAIN_ALIASES=<space-separated aliases, if any>, and
     TOOLCHAIN_PACKAGE_CACHE=<implied package cache, if any>.
2. Add completions (bash, zsh, PowerShell) and update docs/extending.md if needed
   (keep README.md concise; toolchains are discovered dynamically via --list-toolchains).
3. If the toolchain has a package manager with a well-known global cache, add a
   package-caches/<name>/ definition: find the host cache (environment variable,
   then config, then default path, as NuGet does), mount it read-only at
   ~/.<name>-host, and either seed the container's writable cache from it (as npm
   and bun do in go.zsh) or register it as a read-only fallback (as NuGet does).
   Never let the container write to the host cache.
4. Add tests to tests/test-code-it.sh and tests/Test-CodeIt.ps1 mirroring the bun
   ones. Build the image and run the toolchain's --version headlessly.
5. Commit with a conventional commit message.

Do not push. Work only on the current branch.
EOF

ci_add_via_code_it "$name" "$branch" "$repo" "$code_it" "$dry_run" "$prompt" ${forward_args[@]+"${forward_args[@]}"} && exit 0
rc=$?
exit "$rc"
