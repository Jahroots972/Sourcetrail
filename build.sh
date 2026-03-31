#!/usr/bin/env bash
#
# Build the Sourcetrail AppImage via Docker (no system pollution)
#
# Usage:
#   ./build.sh            # Build and extract AppImage to ./out/
#   ./build.sh --no-cache # Rebuild from scratch
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
OUT_DIR="$SCRIPT_DIR/out"

DOCKER_ARGS=()
if [[ "${1:-}" == "--no-cache" ]]; then
    DOCKER_ARGS+=(--no-cache)
    shift
fi

echo "==> Building Sourcetrail AppImage in Docker..."
mkdir -p "$OUT_DIR"

# Multi-stage build: the 'export' stage contains only the AppImage
docker build "${DOCKER_ARGS[@]}" --output "type=local,dest=$OUT_DIR" "$SCRIPT_DIR"

chmod +x "$OUT_DIR/Sourcetrail-x86_64.AppImage"

echo ""
echo "========================================="
echo " AppImage: $OUT_DIR/Sourcetrail-x86_64.AppImage"
echo " Size:     $(du -h "$OUT_DIR/Sourcetrail-x86_64.AppImage" | cut -f1)"
echo "========================================="
echo ""
echo "Run with: $OUT_DIR/Sourcetrail-x86_64.AppImage"
