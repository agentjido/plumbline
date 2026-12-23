#!/usr/bin/env bash
set -euo pipefail

# Lynx builds with Lake when Mix compiles test dependencies.
if ! command -v elan >/dev/null; then
  sudo apt-get update -qq
  sudo apt-get install -y elan
fi
elan toolchain install "$(cat lean-toolchain)"
lake --version
