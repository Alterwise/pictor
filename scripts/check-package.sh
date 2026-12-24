#!/bin/bash
# 发版前检查编出来的安装包：扫 .app 和 .zip 里每个文件的原始字节（包括主程序），
# 找本机路径、本机用户名、邮箱，以及本机登记的不许出现的词。扫到就列出来并返回失败。
# check-privacy.sh 只看仓库里的文件和提交，看不到编译留在程序里的内容，所以另有这一道。
#
# 用法：./scripts/check-package.sh <.app 或 .zip>...
#
# 本机自己的信息（家目录、用户名、git 邮箱）是运行时读出来比对的，不写进仓库。
# 不许出现的词（比如公司名）登记在本机的 git 配置里，也不进仓库；一个都没登记就算没通过：
#   git config --add pictor.blockedWord <词>
set -uo pipefail

if [[ $# -eq 0 ]]; then
    echo "用法：$0 <.app 或 .zip>..."
    exit 2
fi

REPO=$(cd "$(dirname "$0")/.." && pwd)
user=$(id -un)
mail=$(git -C "$REPO" config user.email || true)
blocked=()
while IFS= read -r word; do [[ -n "$word" ]] && blocked+=("$word"); done \
    < <(git -C "$REPO" config --get-all pictor.blockedWord || true)
if [[ ${#blocked[@]} -eq 0 ]]; then
    echo "还没登记不许出现的词，先运行 git config --add pictor.blockedWord <词>。"
    exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
problems=0

# 先原样扫；没扫到再去掉零字节扫一遍（UTF-16 文字在字母之间夹着零字节）。
scan() {
    local label=$1 file=$2 name=$3; shift 3
    local hits count
    hits=$(LC_ALL=C grep -ao "$@" -- "$file" 2>/dev/null)
    [[ -z "$hits" ]] && hits=$(LC_ALL=C tr -d '\000' < "$file" | LC_ALL=C grep -ao "$@" 2>/dev/null)
    [[ -z "$hits" ]] && return
    count=$(wc -l <<< "$hits" | tr -d ' ')
    echo "  [$label] ${name}：$count 处，例如 $(head -1 <<< "$hits")"
    problems=$((problems + 1))
}

scan_file() {
    local file=$1 name=$2 word
    scan "本机路径" "$file" "$name" -E '/(Users|home)/[A-Za-z0-9._-]+'
    scan "家目录" "$file" "$name" -F "$HOME"
    [[ ${#user} -ge 3 ]] && scan "本机用户名" "$file" "$name" -w -F "$user"
    # zip 本身是压缩过的字节，几兆里会碰巧凑出像短邮箱的串，不按邮箱的样子扫；里面的文件解压后都会扫到。
    [[ "$name" == "zip 本身" ]] || scan "邮箱" "$file" "$name" -E '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z0-9.-]*[A-Za-z]{2,}'
    [[ -n "$mail" ]] && scan "本机 git 邮箱" "$file" "$name" -i -F "$mail"
    for word in "${blocked[@]}"; do scan "不许出现的词" "$file" "$name" -i -F "$word"; done
}

for package in "$@"; do
    echo "==> 检查安装包 $package"
    if [[ -d "$package" ]]; then
        tree=$package
    elif [[ -f "$package" && "$package" == *.zip ]]; then
        tree=$(mktemp -d "$TMP/XXXXXX")
        # 用 unzip 解，扩展属性会留成 __MACOSX 里的文件，一样扫得到。
        unzip -q "$package" -d "$tree" || { echo "解不开 $package"; exit 1; }
        scan_file "$package" "zip 本身"
    else
        echo "找不到 ${package}，或者不是 .app、.zip。"
        exit 1
    fi
    (cd "$tree" && find . -print) > "$TMP/names"
    scan_file "$TMP/names" "文件名"
    checked=0
    while IFS= read -r -d '' file; do
        scan_file "$file" "${file#"$tree"/}"
        # 调试编译的 App 能把更新地址改到本机（测试用），这种包不能发。
        if LC_ALL=C grep -aqF -e "update.debug" -- "$file"; then
            echo "  [调试编译] ${file#"$tree"/}：带着测试用的更新入口，要用 release 编译"
            problems=$((problems + 1))
        fi
        checked=$((checked + 1))
    done < <(find "$tree" -type f -print0)
    [[ $checked -gt 0 ]] || { echo "$package 里没有文件。"; exit 1; }
    echo "    扫了 $checked 个文件"
done

if [[ $problems -gt 0 ]]; then
    echo "==> 安装包里有 $problems 处不该公开的内容，先处理再发版。"
    exit 1
fi
echo "==> 安装包里没发现个人信息。"
