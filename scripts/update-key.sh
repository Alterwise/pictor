#!/bin/bash
# 管更新包的签名密钥。私钥只在这台 Mac 的登录钥匙串里，这里只会打印公钥。
#
#   ./scripts/update-key.sh create    第一次用：生成密钥，存进钥匙串，打印公钥
#   ./scripts/update-key.sh public    再看一次公钥
#   ./scripts/update-key.sh rotate    换密钥：再生成一把新的，之后每次两把一起签
#   ./scripts/update-key.sh import    换电脑、重装系统后，从备份恢复
#
# 每次签名（发版时）系统都会弹窗问要不要让 update-signer 用这把密钥，点「允许」，不要点「始终允许」：
# 每次都问，才能保证没有别的程序悄悄拿它签名。怎么备份、怎么换、丢了怎么办，见 docs/updates.md。
set -euo pipefail
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p)" == *CommandLineTools* && -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
cd "$(dirname "$0")/.."
case "${1:-}" in
    create|public|rotate|import|sign) ;;
    *) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
swift build --scratch-path .build-xcode --product update-signer >&2
exec "$(swift build --scratch-path .build-xcode --show-bin-path)/update-signer" "$@"
