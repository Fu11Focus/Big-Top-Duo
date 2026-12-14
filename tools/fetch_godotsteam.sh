#!/usr/bin/env bash
# Ставить плагін GodotSteam (GDExtension) у addons/godotsteam/ з офіційного релізу на Codeberg і звіряє контрольну
# суму архіву. Це єдиний спосіб отримати плагін: його бінарники в git не лежать (див. addons/godotsteam/VERSION.md).
# Без плагіна гра й тести працюють, недоступний лише Steam.
#
# Запуск із кореня проєкту:
#   macOS / Linux:  tools/fetch_godotsteam.sh
#   Windows:        у Git Bash (ставиться разом із Git for Windows):  bash tools/fetch_godotsteam.sh
# Потім один раз:   godot --headless --path . --import
# Потрібні curl, unzip і shasum або sha256sum (у macOS і Git Bash вони є).
#
# Лишає тільки платформи гри (macOS universal, Windows x86_64, Linux x86_64) і прибирає редакторний «оновлювач»
# плагіна: той качає нові версії без контрольної суми й перезаписує теку, а його скрипти потрапили б у пакет гри.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="4.24"
URL="https://codeberg.org/godotsteam/godotsteam/releases/download/v${VERSION}-gde/godotsteam-${VERSION}-gdextension-plugin-4.4.zip"
SHA256="d4358888959a03f4df0c71aafbcdca8f34b8cb9d4522aa5c8454f0e9e3debbf7"
# Теки архіву, які грі не потрібні (Android, 32 біти, Linux arm64).
UNUSED="androidarm64 linux32 linuxarm64 win32"
# Редакторний оновлювач плагіна.
UPDATER="plugin.cfg godotsteam_plugin.gd godotsteam_plugin.gd.uid editor"
DEST="addons/godotsteam"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/godotsteam.zip" "$URL"
if command -v shasum >/dev/null 2>&1; then
  actual="$(shasum -a 256 "$tmp/godotsteam.zip" | cut -d' ' -f1)"
elif command -v sha256sum >/dev/null 2>&1; then
  actual="$(sha256sum "$tmp/godotsteam.zip" | cut -d' ' -f1)"
else
  echo "Немає ні shasum, ні sha256sum: не можу звірити контрольну суму" >&2
  exit 1
fi
# у Windows sha256sum може додати «\» на початку рядка
actual="${actual#\\}"
if [ "$actual" != "$SHA256" ]; then
  echo "Контрольна сума архіву не збігається: $actual (очікувалась $SHA256)" >&2
  exit 1
fi
unzip -q "$tmp/godotsteam.zip" -d "$tmp/unpacked"
src="$tmp/unpacked/addons/godotsteam"
for item in $UNUSED $UPDATER; do
  rm -rf "${src:?}/$item"
done

# Стару теку плагіна прибираємо повністю (щоб не лишилось файлів від іншої версії), крім нашого VERSION.md
mkdir -p "$DEST"
find "$DEST" -mindepth 1 -maxdepth 1 ! -name VERSION.md -exec rm -rf {} +
cp -R "$src/." "$DEST/"
echo "GodotSteam $VERSION → $DEST/ (далі: godot --headless --path . --import)"
