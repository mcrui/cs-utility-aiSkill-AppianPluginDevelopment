#!/usr/bin/env bash
# Installs the standard plug-in JDK (Eclipse Temurin 17) into ~/.jdks/temurin-17 if it is not
# already there, then prints its path. No admin rights, no installer, nothing global is changed:
# the system JAVA_HOME and PATH are left alone.
#
# Usage:
#   ensure-jdk17.sh                      # install if missing, print the JDK path
#   export JAVA_HOME="$(ensure-jdk17.sh)" PATH="$(ensure-jdk17.sh)/bin:$PATH"
#
# Why Java 17: the Appian Plug-in SDK (26.x) is Java 17 bytecode, the shared GitLab CI image
# voltron17 is Java 17, Spotless 8 needs Gradle to run on 17+, and Gradle 7.3.x (used by older
# plug-in repos) cannot run on anything newer than 17. JDK 17 is the one version that works for
# every plug-in repo.
#
# Works in Git Bash on Windows, Linux and macOS. Downloads from the Adoptium API and verifies the
# SHA-256 checksum it publishes.
set -euo pipefail

JDK_DIR="${PLUGIN_JDK17_HOME:-$HOME/.jdks/temurin-17}"

if [ -x "$JDK_DIR/bin/java" ] || [ -x "$JDK_DIR/bin/java.exe" ]; then
  echo "$JDK_DIR"
  exit 0
fi

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) os=windows; ext=zip ;;
  Darwin*)              os=mac;     ext=tar.gz ;;
  *)                    os=linux;   ext=tar.gz ;;
esac
case "$(uname -m)" in
  arm64|aarch64) arch=aarch64 ;;
  *)             arch=x64 ;;
esac

api="https://api.adoptium.net/v3/assets/latest/17/hotspot?os=$os&architecture=$arch&image_type=jdk&vendor=eclipse"
meta="$(curl -fsSL "$api")"
read -r link sha name < <(printf '%s' "$meta" | python -c "
import json, sys
p = json.load(sys.stdin)[0]['binary']['package']
print(p['link'], p['checksum'], p['name'])" | tr -d '\r')  # Windows Python ends lines with CRLF

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
echo "Downloading $name ..." >&2
curl -fsSL -o "$tmp/$name" "$link"

actual="$(sha256sum "$tmp/$name" | cut -d' ' -f1)"
if [ "$actual" != "$sha" ]; then
  echo "Checksum mismatch for $name: expected $sha, got $actual" >&2
  exit 1
fi

mkdir -p "$tmp/x"
if [ "$ext" = zip ]; then unzip -q "$tmp/$name" -d "$tmp/x"; else tar -xzf "$tmp/$name" -C "$tmp/x"; fi
top="$(find "$tmp/x" -mindepth 1 -maxdepth 1 -type d | head -1)"
# macOS archives nest the JDK under Contents/Home.
[ -d "$top/Contents/Home" ] && top="$top/Contents/Home"

mkdir -p "$(dirname "$JDK_DIR")"
mv "$top" "$JDK_DIR"
echo "Installed $name to $JDK_DIR" >&2
echo "$JDK_DIR"
