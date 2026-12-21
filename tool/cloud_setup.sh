#!/usr/bin/env bash
# Installs the Flutter SDK this project is built with, for a Claude Code
# cloud session (Linux). Safe to run twice: it skips what is already there.
#
# Either paste this file's contents into the environment's setup script at
# claude.ai/code, or run `bash tool/cloud_setup.sh` inside a session.
set -euo pipefail

# The version .github/workflows/pages.yml builds the live site with.
VERSION=3.47.7
DIR="${FLUTTER_HOME:-$HOME/flutter}"

if [ ! -x "$DIR/bin/flutter" ]; then
  git clone --quiet --depth 1 --branch "$VERSION" https://github.com/flutter/flutter.git "$DIR"
  # Flutter reads its version from the tag; a shallow clone can miss it.
  git -C "$DIR" fetch --quiet --depth 1 origin "refs/tags/$VERSION:refs/tags/$VERSION" || true
fi
git config --global --add safe.directory "$DIR"

export PATH="$DIR/bin:$PATH"
for rc in "$HOME/.bashrc" "$HOME/.profile"; do
  grep -qs "$DIR/bin" "$rc" || echo "export PATH=\"$DIR/bin:\$PATH\"" >> "$rc"
done
if [ -w /usr/local/bin ]; then
  ln -sf "$DIR/bin/flutter" /usr/local/bin/flutter
  ln -sf "$DIR/bin/dart" /usr/local/bin/dart
fi

flutter config --no-analytics > /dev/null
flutter precache --web > /dev/null
if [ -f pubspec.yaml ]; then flutter pub get; fi
flutter --version
