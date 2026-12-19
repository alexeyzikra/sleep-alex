#!/bin/zsh
# Двойной щелчок по этому файлу запускает дневник сна.

cd "$(dirname "$0")" || exit 1

fail() {
  echo ""
  echo "$1"
  echo ""
  read -r "?Нажмите Enter, чтобы закрыть окно..."
  exit 1
}

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
command -v node >/dev/null 2>&1 || fail "Не найден Node.js. Установите его с https://nodejs.org"

NODE_MAJOR="$(node -p 'process.versions.node.split(".")[0]')"
[ "$NODE_MAJOR" -ge 22 ] || fail "Нужен Node.js 22 или новее."

if [ ! -f node_modules/vite/bin/vite.js ]; then
  echo "Первый запуск: ставлю сборщик (нужен интернет)..."
  npm ci || fail "Не удалось установить зависимости."
fi

node node_modules/vite/bin/vite.js build --logLevel warn || fail "Не удалось собрать приложение."

exec node server.mjs
