#!/usr/bin/env bash
# Build du site par Vercel, qui ne fournit pas Flutter : installe la version épinglée, puis compile.
set -euo pipefail

VERSION=3.50.3
COMMIT=493b58a7f990b9f69491a0116208c713946ece77
SDK="${FLUTTER_SDK_DIR:-${TMPDIR:-/tmp}/flutter-$VERSION}"

case "${API_BASE_URL:-}" in
  https://*/api/v1) ;;
  *) echo 'API_BASE_URL absente ou invalide (attendu : https://<api>/api/v1)' >&2; exit 1 ;;
esac

cd "$(dirname "$0")/.."
git clone --quiet --depth 1 --branch "$VERSION" https://github.com/flutter/flutter.git "$SDK"
# Une étiquette peut être déplacée, pas un commit.
if [ "$(git -C "$SDK" rev-parse HEAD)" != "$COMMIT" ]; then
  echo "Flutter $VERSION : commit inattendu" >&2
  exit 1
fi
git config --global --add safe.directory "$SDK"
export PATH="$SDK/bin:$PATH" CI=true

flutter --disable-analytics >/dev/null
flutter pub get --enforce-lockfile
flutter build web --release --no-web-resources-cdn --dart-define=API_BASE_URL="$API_BASE_URL"
