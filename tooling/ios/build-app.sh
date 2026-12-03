#!/usr/bin/env bash
# Build the iOS app with the on-device engine bundled.
#
# `flutter build ios` alone produces a remote-only package: the Xcode phase
# skips the engine when app/ios/Engine/.ready is absent. This wrapper prepares
# that directory first, then calls the normal build script.
#
#   tooling/ios/build-app.sh --simulator --debug
#   tooling/ios/build-app.sh --release --no-codesign
#
# Pass --refresh-engine to rebuild a stale runtime, or --skip-engine to build a
# remote-only package deliberately. Any other arguments go to `flutter build ios`.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
ENGINE="$ROOT/app/ios/Engine"
# Homebrew can put a broken standalone rustc ahead of rustup; prefer the proxy
# that honours tooling/ios/phone-self-runner/rust-toolchain.toml.
if [[ -d "$HOME/.cargo/bin" ]]; then
  PATH="$HOME/.cargo/bin:$PATH"
fi
# iSH's Linux guest build wants Homebrew's LLVM and lld, which are keg-only.
if command -v brew >/dev/null 2>&1; then
  for formula in llvm lld; do
    prefix="$(brew --prefix "$formula" 2>/dev/null || true)"
    [[ -n "$prefix" && -d "$prefix/bin" ]] && PATH="$PATH:$prefix/bin"
  done
fi
export PATH
REFRESH=0
SKIP=0
ARGS=()

for arg in "$@"; do
  case "$arg" in
    --refresh-engine) REFRESH=1 ;;
    --skip-engine) SKIP=1 ;;
    *) ARGS+=("$arg") ;;
  esac
done

if (( SKIP )); then
  printf 'Building without the on-device engine (remote hosts only).\n'
else
  if [[ -f "$ENGINE/.ready" && "$REFRESH" -eq 0 ]]; then
    printf 'Reusing prepared engine in %s (pass --refresh-engine to rebuild).\n' "$ENGINE"
  else
    PYTHON="${PYTHON:-}"
    if [[ -n "$PYTHON" ]]; then
      "$PYTHON" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)' || {
        printf 'PYTHON=%s is older than 3.11; unset it or point it at a newer interpreter\n' "$PYTHON" >&2
        exit 1
      }
    else
      for candidate in python3.14 python3.13 python3.12 python3.11 python3; do
        if command -v "$candidate" >/dev/null 2>&1 &&
          "$candidate" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)' 2>/dev/null; then
          PYTHON="$(command -v "$candidate")"
          break
        fi
      done
      if [[ -z "$PYTHON" ]]; then
        printf 'prepare-engine needs python3 >= 3.11; set PYTHON to one\n' >&2
        exit 1
      fi
    fi
    printf 'Preparing the on-device engine with %s...\n' "$PYTHON"
    PYTHON="$PYTHON" bash "$ROOT/tooling/ios/prepare-engine.sh"
  fi

  [[ -f "$ENGINE/.ready" ]] || {
    printf 'Engine preparation did not produce %s/.ready\n' "$ENGINE" >&2
    exit 1
  }
fi

cd "$ROOT/app"
if (( ${#ARGS[@]} )); then
  exec bash ../tooling/ios/build.sh "${ARGS[@]}"
else
  exec bash ../tooling/ios/build.sh
fi
