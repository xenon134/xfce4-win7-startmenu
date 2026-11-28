#!/usr/bin/env bash
#
# Build the patched whisker menu in a throwaway podman container.
# The plugin lands in ./out/libwhiskermenu.so.
#
#   ./build.sh          incremental build
#   ./build.sh clean    remove build artifacts first
#   ./build.sh image    force-rebuild the dependency image

set -euo pipefail

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
IMAGE="xfce4-whiskermenu-build:2.10"

command -v podman >/dev/null || { echo "error: podman missing" >&2; exit 1; }

export TMPDIR=/mnt/podman-store/tmp
mkdir -p "$TMPDIR"

case "${1:-}" in
    clean)
        rm -rf "$HERE/build"
        echo "cleaned"
        exit 0
        ;;
    image)
        podman rmi -f "$IMAGE" 2>/dev/null || true
        ;;
esac

if ! podman image exists "$IMAGE"; then
    echo ">> building dependency image (first run only)"
    podman build --network=host -t "$IMAGE" "$HERE"
fi

mkdir -p "$HERE/out"

# The build image has no git, so vcs_tag() would fail to stamp the revision.
# Provide a tiny stub that reports the host's current revision instead.
REVISION="$(git -C "$HERE" rev-parse --short HEAD 2>/dev/null || echo UNKNOWN)"
GIT_STUB="$TMPDIR/git-stub"
mkdir -p "$GIT_STUB"
printf '#!/bin/sh\necho %s\n' "$REVISION" > "$GIT_STUB/git"
chmod +x "$GIT_STUB/git"

# Rootless podman here has no pasta for the default network namespace and no
# working systemd cgroup delegation, so fall back to a network-less container.
PODMAN_ARGS=(--rm --userns=keep-id -v "$HERE:/src" -v "$GIT_STUB:/git-stub:ro" -w /src)
if command -v pasta >/dev/null 2>&1; then
    PODMAN_ARGS+=(--network=host)
else
    PODMAN_ARGS+=(--network=none --cgroup-manager=cgroupfs)
fi

podman run "${PODMAN_ARGS[@]}" \
    -e PATH="/git-stub:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    "$IMAGE" \
    bash -euc '
        if [ ! -d build ]; then
            meson setup build --prefix=/usr --libdir=lib/x86_64-linux-gnu
        fi
        ninja -C build
    '

cp -f "$HERE/build/panel-plugin/libwhiskermenu.so" "$HERE/out/libwhiskermenu.so"
echo
echo "built: $HERE/out/libwhiskermenu.so"
file "$HERE/out/libwhiskermenu.so"
