#!/bin/bash
# Упаковка «Крысы» в установщик .pkg с мастером и образ .dmg с перетаскиванием.
# Подпись — ad-hoc (Developer ID нет), нотаризация недоступна.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
BUILD="$ROOT/build"
APP="$ROOT/Крыса.app"
PKG="$BUILD/Крыса-$VERSION.pkg"
DMG="$BUILD/Крыса-$VERSION.dmg"

echo "== 1/4 сборка приложения =="
./build.sh

echo "== 2/4 .pkg с мастером установки =="
PKGROOT="$BUILD/pkg-root"
rm -rf "$PKGROOT"
mkdir -p "$PKGROOT"
ditto "$APP" "$PKGROOT/Крыса.app"

COMPONENT="$BUILD/component.pkg"
pkgbuild --root "$PKGROOT" --identifier ru.koragin.krisa --version "$VERSION" \
    --install-location /Applications "$COMPONENT" > /dev/null

RES="$BUILD/pkg-resources"
rm -rf "$RES"
mkdir -p "$RES"
cat > "$RES/welcome.html" <<HTML
<html><head><meta charset="utf-8"><style>
body{font-family:-apple-system,Helvetica,sans-serif;font-size:13px;line-height:1.5;color:#222}
h2{font-size:20px;margin-bottom:8px}
small{color:#666}
</style></head><body>
<h2>Крыса $VERSION</h2>
<p>Своя утилита для macOS на Swift: процессы, автозапуск, приложения и их следы, очистка, диски.
Внешние утилиты и Mole не нужны.</p>
<p>Установщик положит приложение в папку «Программы».</p>
<p><small>Приложение не подписано сертификатом Apple Developer ID, поэтому при первом запуске
macOS может предупредить, что разработчик не подтверждён. Как открыть — написано на последнем
экране установщика.</small></p>
</body></html>
HTML
cat > "$RES/conclusion.html" <<HTML
<html><head><meta charset="utf-8"><style>
body{font-family:-apple-system,Helvetica,sans-serif;font-size:13px;line-height:1.5;color:#222}
h2{font-size:20px;margin-bottom:8px}
code{background:#f2f2f2;padding:2px 5px;border-radius:3px}
</style></head><body>
<h2>Готово</h2>
<p>Откройте «Программы» и запустите «Крысу».</p>
<p>Если macOS пишет «Разработчик не подтверждён»: откройте
«Системные настройки» → «Конфиденциальность и безопасность», прокрутите вниз до раздела
«Безопасность» и нажмите «Всё равно открыть». После этого приложение запустится.</p>
</body></html>
HTML
cat > "$RES/license.txt" <<TXT
Крыса распространяется под лицензией GNU General Public License v3.0.
Полный текст — в файле LICENSE репозитория https://github.com/mrstbron-creator/krisa
Приложение предоставляется как есть, без гарантий.
TXT
cat > "$BUILD/distribution.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>Крыса $VERSION</title>
    <organization>ru.koragin.krisa</organization>
    <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
    <options customize="never" require-scripts="false" hostArchitectures="x86_64,arm64"/>
    <license file="license.txt"/>
    <welcome file="welcome.html"/>
    <conclusion file="conclusion.html"/>
    <choices-outline>
        <line choice="default"><line choice="krisa"/></line>
    </choices-outline>
    <choice id="default"/>
    <choice id="krisa" visible="false"><pkg-ref id="ru.koragin.krisa"/></choice>
    <pkg-ref id="ru.koragin.krisa" version="$VERSION">component.pkg</pkg-ref>
</installer-gui-script>
XML
rm -f "$PKG"
productbuild --distribution "$BUILD/distribution.xml" --resources "$RES" \
    --package-path "$BUILD" "$PKG" > /dev/null

echo "== 3/4 .dmg с перетаскиванием =="
DMGROOT="$BUILD/dmg-root"
rm -rf "$DMGROOT"
mkdir -p "$DMGROOT"
ditto "$APP" "$DMGROOT/Крыса.app"
ln -s /Applications "$DMGROOT/Applications"
rm -f "$DMG"
hdiutil create -volname "Крыса $VERSION" -srcfolder "$DMGROOT" -ov -format UDZO "$DMG" > /dev/null

echo "== 4/4 проверка =="
lipo -info "$APP/Contents/MacOS/Krisa"
codesign --verify --deep --strict "$APP" && echo "подпись приложения: корректна (ad-hoc)"
hdiutil verify "$DMG" > /dev/null && echo "dmg: цел"
pkgutil --payload-files "$PKG" | head -5
echo
echo "Готово:"
echo "  $PKG"
echo "  $DMG"
