#!/usr/bin/env bash
# =============================================================================
# .devcontainer/link-build-output.sh
#
# Moves the backend's build output off the workspace bind mount (postStartCommand).
#
# On a macOS host the workspace is shared into the VM over virtiofs, where small
# file I/O is ~200x slower than the container's own disk (3000 tiny files: 59 s
# vs 0.26 s). A .NET build is almost all small-file I/O in bin/ and obj/, so a
# rebuild after touching a widely referenced project spent ~12 min waiting on the
# mount and <1 min on CPU.
#
# Each project's bin/ and obj/ becomes a symlink into the mspprocess-dotnet-build
# named volume (mounted at DOTNET_BUILD_ROOT), mirroring the repo layout. Paths
# seen by MSBuild, `dotnet test` and tests that walk up from AppContext.BaseDirectory
# to AlertManager.sln stay the same.
#
# Trade-off: the symlinks point inside the container, so a build run on the HOST
# (outside the devcontainer) will fail on them. Set DOTNET_BUILD_ON_VOLUME=false
# and restart the container to go back to in-tree output (the script then
# removes the symlinks).
# =============================================================================
set -euo pipefail
trap 'echo "[ERROR] link-build-output.sh failed at line $LINENO while running: $BASH_COMMAND" >&2' ERR

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
WS_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BACKEND_ROOT="$WS_ROOT/${BACKEND_DIR_NAME:-MSPProcess}"
BUILD_ROOT="${DOTNET_BUILD_ROOT:-/dotnet-build}"
TRASH_ROOT="$WS_ROOT/.adlc-artifacts/build-trash"

[ -d "$BACKEND_ROOT/.git" ] || { echo "[INFO] link-build-output: no backend checkout at $BACKEND_ROOT, nothing to do."; exit 0; }

projects() {
  git -C "$BACKEND_ROOT" ls-files '*.csproj' | xargs -r -n1 dirname | sort -u
}

if [ "${DOTNET_BUILD_ON_VOLUME:-true}" != "true" ]; then
  projects | while IFS= read -r dir; do
    for out in bin obj; do
      link="$BACKEND_ROOT/$dir/$out"
      [ -L "$link" ] && rm "$link"
    done
  done
  echo "[INFO] link-build-output: DOTNET_BUILD_ON_VOLUME=false, build output stays in the source tree."
  exit 0
fi

[ -d "$BUILD_ROOT" ] || { echo "[WARN] link-build-output: $BUILD_ROOT is not mounted, build output stays in the source tree." >&2; exit 0; }

exclude="$BACKEND_ROOT/.git/info/exclude"
mkdir -p "$(dirname "$exclude")"
for pattern in '[Bb]in' '[Oo]bj'; do
  grep -qxF "$pattern" "$exclude" 2>/dev/null || echo "$pattern" >> "$exclude"
done

linked=0
batch="$TRASH_ROOT/$$"
while IFS= read -r dir; do
  for out in bin obj; do
    link="$BACKEND_ROOT/$dir/$out"
    target="$BUILD_ROOT/$dir/$out"
    mkdir -p "$target"
    if [ -L "$link" ] && [ "$(readlink "$link")" = "$target" ]; then
      continue
    fi
    if [ -e "$link" ] || [ -L "$link" ]; then
      mkdir -p "$batch/$dir"
      mv "$link" "$batch/$dir/$out"
    fi
    ln -s "$target" "$link"
    linked=$((linked + 1))
  done
done < <(projects)

if [ -d "$TRASH_ROOT" ]; then
  nohup rm -rf "$TRASH_ROOT" >/dev/null 2>&1 &
fi

echo "[INFO] link-build-output: $linked bin/obj links created under $BUILD_ROOT (old output removed in the background)."
