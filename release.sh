#!/bin/bash
# Сборка и публикация релиза «Крысы» на GitHub.
#
#   ./release.sh                 — только собрать архив build/Krisa-<версия>-macOS.zip
#   GH_TOKEN=... ./release.sh    — собрать и опубликовать релиз на GitHub
#
# Версия берётся из Info.plist (CFBundleShortVersionString).
# Перед релизом увеличьте её и закоммитьте изменения.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

REPO="mrstbron-creator/krisa"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
BUILD_NUMBER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" Info.plist)
TAG="v$VERSION"

echo "== Версия $VERSION (сборка $BUILD_NUMBER) =="
./build.sh

ZIP="build/Krisa-$VERSION-macOS.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "Крыса.app" "$ZIP"
echo "Архив: $ZIP"

if [[ -z "${GH_TOKEN:-}" ]]; then
    echo
    echo "GH_TOKEN не задан — релиз не опубликован."
    echo "Создайте релиз вручную: https://github.com/$REPO/releases/new?tag=$TAG"
    echo "и приложите файл $ZIP."
    exit 0
fi

if [[ -n "$(git status --porcelain)" ]]; then
    echo
    echo "Внимание: есть незакоммиченные изменения. Закоммитьте их, иначе они не попадут в релиз."
fi

git push origin HEAD >/dev/null 2>&1 || echo "Внимание: не удалось выполнить git push (проверьте доступ к репозиторию)."

echo "== Создаю релиз $TAG =="
NOTES="Крыса $VERSION. Обновление установится само: приложение проверит GitHub при следующем запуске."
RESPONSE=$(curl -s -X POST \
    -H "Authorization: Bearer $GH_TOKEN" \
    -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/$REPO/releases" \
    -d "{\"tag_name\":\"$TAG\",\"name\":\"Крыса $VERSION\",\"body\":\"$NOTES\",\"draft\":false,\"prerelease\":false}")

RELEASE_ID=$(printf '%s' "$RESPONSE" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('id') or '')")
if [[ -z "$RELEASE_ID" ]]; then
    printf '%s\n' "$RESPONSE" | python3 -c "import sys,json; d=json.load(sys.stdin); print('Ошибка:', d.get('message'))"
    echo "Возможно, релиз $TAG уже существует."
    exit 1
fi

echo "== Загружаю архив =="
curl -s -X POST \
    -H "Authorization: Bearer $GH_TOKEN" \
    -H "Content-Type: application/zip" \
    --data-binary @"$ZIP" \
    "https://uploads.github.com/repos/$REPO/releases/$RELEASE_ID/assets?name=$(basename "$ZIP")" \
    | python3 -c "import sys,json; d=json.load(sys.stdin); print('Опубликовано:', d.get('browser_download_url') or d.get('message'))"

echo "Готово: https://github.com/$REPO/releases/tag/$TAG"
