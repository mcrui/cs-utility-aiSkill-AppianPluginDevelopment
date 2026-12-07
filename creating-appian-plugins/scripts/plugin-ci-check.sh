#!/usr/bin/env bash
# Runs the Gradle commands the shared internal GitLab plug-in pipeline runs, locally, on the
# standard JDK 17 (installed by ensure-jdk17.sh if missing). Run it from a plug-in repo root, or
# pass the repo path. Run it before opening or updating a merge request: most of those jobs run only
# in MR pipelines, so a pushed branch can look green while the MR fails.
#
# Usage:
#   plugin-ci-check.sh [repo-dir]
#
# JAVA_HOME and PATH are set for this script's own process only; the caller's shell and the
# system settings are not changed.
#
# Mirrors (from appian/prod/connected-system-plugins-infrastructure, ref stable):
#   Build dev        gw build                                  (includes test and spotlessCheck)
#   Run Check Style  gw checkstyleMain checkstyleTest --continue
#   SonarQube dev    gw sonarqube                              (--dry-run here: no server or token)
# Not mirrored: Lint dev (python3 /scripts/lint_version.py, needs the CI image) and the
# security/CVE/licence jobs.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="${1:-.}"
cd "$repo" || { echo "No such directory: $repo" >&2; exit 2; }
[ -f gradlew ] || { echo "No gradlew in $(pwd). Run from a plug-in repo root." >&2; exit 2; }

JAVA_HOME="$("$here/ensure-jdk17.sh")" || exit 1
export JAVA_HOME
export PATH="$JAVA_HOME/bin:$PATH"

# Gradle's own start-up output can hide failures; print a summary at the end.
results=()
run() {
  local label="$1"; shift
  echo
  echo "=== $label: ./gradlew $*"
  if ./gradlew --no-daemon "$@"; then
    results+=("PASS  $label")
  else
    results+=("FAIL  $label")
  fi
}

echo "=== Environment (show this as evidence of the Java version used)"
java -version 2>&1
./gradlew --no-daemon --version | grep -E '^(Gradle|JVM)'

run "Build dev"       build
run "Run Check Style" checkstyleMain checkstyleTest --continue
run "SonarQube dev"   sonarqube --dry-run

echo
echo "=== Summary ($(pwd))"
printf '%s\n' "${results[@]}"
printf '%s\n' "${results[@]}" | grep -q '^FAIL' && exit 1
exit 0
