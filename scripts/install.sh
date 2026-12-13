#!/bin/bash
# 一条命令：编译（通用二进制）、签名、装进 /Applications。
#
# 默认装好后不启动：四期全做完正式切换之前，作者照常用原来的截图 App，
# Pictor 和它同时开着会抢同一套快捷键。要装完马上启动，加 --launch。
set -euo pipefail

cd "$(dirname "$0")/.."
LAUNCH=0
[[ "${1:-}" == "--launch" ]] && LAUNCH=1

./scripts/build-app.sh

TARGET=/Applications/Pictor.app
WAS_RUNNING=0
if pgrep -x Pictor >/dev/null; then
    WAS_RUNNING=1
    echo "==> 退出正在运行的 Pictor"
    osascript -e 'tell application id "io.github.maxiaoyancn.pictor" to quit' >/dev/null 2>&1 || pkill -x Pictor || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Pictor >/dev/null || break; /bin/sleep 0.3; done
fi

echo "==> 安装到 $TARGET"
rm -rf "$TARGET"
ditto build/app.noindex/Pictor.app "$TARGET"

if [[ $LAUNCH -eq 1 || $WAS_RUNNING -eq 1 ]]; then
    echo "==> 启动"
    open "$TARGET"
fi
echo "完成。"
