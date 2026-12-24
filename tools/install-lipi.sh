#!/bin/bash
# Install Lipi Terminal on an Apple silicon Mac.
#
#   curl -fsSL https://github.com/cshintov/lipi-terminal/raw/master/tools/install-lipi.sh | bash
#
# What it does: finds the newest release, downloads the ZIP, compares its
# SHA-256 with the one GitHub records for that file, unpacks it, puts
# "Lipi Terminal.app" in Applications and opens it.
#
# What it does not do: it never uses sudo, never changes Gatekeeper, never
# touches iTerm2 or its settings, and never changes Lipi settings.
#
# Options (after "bash -s --" when piping):
#   --tag <tag>   install that release, not the newest one
#   --dir <dir>   install into this folder (default: /Applications)
#   --no-open     do not open the app at the end

set -euo pipefail

REPO_URL="https://github.com/cshintov/lipi-terminal"
ASSET="Lipi-Terminal-macOS-arm64.zip"
APP_NAME="Lipi Terminal.app"

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  BOLD=$'\033[1m'; RED=$'\033[31m'; GREEN=$'\033[32m'; DIM=$'\033[2m'; RESET=$'\033[0m'
else
  BOLD=""; RED=""; GREEN=""; DIM=""; RESET=""
fi

step() { printf '%s==>%s %s\n' "$BOLD" "$RESET" "$1"; }
note() { printf '    %s%s%s\n' "$DIM" "$1" "$RESET"; }
fail() { printf '%serror:%s %s\n' "$RED" "$RESET" "$1" >&2; exit 1; }

# Read one value from a JSON file with the plutil that ships with macOS.
json() { /usr/bin/plutil -extract "$2" raw -o - "$1" 2>/dev/null; }

main() {
  local tag="" dir="/Applications" open_app=1
  while [ $# -gt 0 ]; do
    case "$1" in
      --tag) [ $# -ge 2 ] || fail "--tag needs a value"; tag="$2"; shift 2 ;;
      --dir) [ $# -ge 2 ] || fail "--dir needs a value"; dir="$2"; shift 2 ;;
      --no-open) open_app=0; shift ;;
      -h|--help) sed -n '2,17p' "$0" 2>/dev/null | sed 's/^# \{0,1\}//'; exit 0 ;;
      *) fail "unknown option: $1" ;;
    esac
  done

  [ "$(uname -s)" = "Darwin" ] || fail "Lipi Terminal runs on macOS only."
  [ "$(uname -m)" = "arm64" ] || fail "This build is for Apple silicon Macs (M1 or newer)."
  [ -d "$dir" ] || fail "Folder not found: $dir"
  [ -w "$dir" ] || fail "Cannot write to $dir. Run again with: --dir \"\$HOME/Applications\""

  local app="$dir/$APP_NAME"
  if pgrep -f "^$app/Contents/MacOS/" >/dev/null 2>&1; then
    fail "Lipi Terminal is running from $dir. Quit it, then run this again."
  fi

  local work
  work="$(mktemp -d "${TMPDIR:-/tmp}/lipi-install.XXXXXX")"
  # shellcheck disable=SC2064
  trap "rm -rf '$work'" EXIT

  step "Finding the release"
  local api="https://api.github.com/repos/${REPO_URL#https://github.com/}/releases"
  local release="$work/release.json" prefix=""
  if [ -n "$tag" ]; then
    curl -fsSL "$api/tags/$tag" -o "$release" || fail "Release not found: $tag"
  else
    # The list is newest first and includes previews.
    curl -fsSL "$api?per_page=5" -o "$release" || fail "Could not reach GitHub."
    prefix="0."
    tag="$(json "$release" "${prefix}tag_name")" || fail "No release found."
  fi

  local i=0 name="" url="" digest=""
  while name="$(json "$release" "${prefix}assets.$i.name")"; do
    if [ "$name" = "$ASSET" ]; then
      url="$(json "$release" "${prefix}assets.$i.browser_download_url")"
      digest="$(json "$release" "${prefix}assets.$i.digest" || true)"
      break
    fi
    i=$((i + 1))
  done
  [ -n "$url" ] || fail "Release $tag has no $ASSET."
  note "$tag"

  step "Downloading"
  local zip="$work/$ASSET"
  local progress="-sS"
  [ -t 2 ] && progress="--progress-bar"
  curl -fL "$progress" "$url" -o "$zip" || fail "Download failed."

  step "Checking the SHA-256"
  local actual expected="${digest#sha256:}"
  actual="$(shasum -a 256 "$zip" | awk '{print $1}')"
  [ -n "$expected" ] && [ "$expected" != "$digest" ] || fail "GitHub gave no SHA-256 for this file. Nothing was installed."
  [ "$actual" = "$expected" ] || fail "SHA-256 mismatch. Expected $expected, got $actual. Nothing was installed."
  note "$actual"

  step "Unpacking"
  mkdir "$work/app"
  ditto -x -k "$zip" "$work/app"
  [ -d "$work/app/$APP_NAME" ] || fail "The ZIP does not hold $APP_NAME."
  codesign --verify --deep "$work/app/$APP_NAME" || fail "The app failed its signature check. Nothing was installed."

  step "Installing into $dir"
  if [ -e "$app" ]; then
    local stamp
    stamp="$(date +%Y%m%d-%H%M%S)"
    mv "$app" "$HOME/.Trash/Lipi Terminal (replaced $stamp).app"
    note "The copy that was there is now in the Bin."
  fi
  mv "$work/app/$APP_NAME" "$app"

  printf '%sLipi Terminal %s is installed.%s\n' "$GREEN" "$tag" "$RESET"
  note "Your iTerm2, if you have one, was not touched."
  if [ "$open_app" = 1 ]; then
    open "$app"
  fi
}

main "$@"
