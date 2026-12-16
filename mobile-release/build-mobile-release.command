#!/bin/bash
# Finder double-click entry. Keep the terminal open so failures remain visible.
cd -- "$(dirname -- "$0")/.." || exit 1
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
if ! command -v node >/dev/null 2>&1 && [ -s "$HOME/.nvm/nvm.sh" ]; then
  . "$HOME/.nvm/nvm.sh" --no-use
  nvm use default --silent
fi
if command -v node >/dev/null 2>&1; then
  node mobile-release/mobile-release.mjs "$@"
  result=$?
else
  echo "未找到 Node.js，请安装 Node.js 22+ 后重试。"
  result=127
fi
echo
if [ -t 0 ]; then
  read -r -p "执行结束（退出码 $result），按回车关闭…" _reply
fi
exit "$result"
