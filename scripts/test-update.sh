#!/bin/bash
# 端到端测试更新：在临时目录里放一份旧版，从本机的假发布源更新，看它换没换成、重新打开的是不是新版。
#
# 用调试编译和临时密钥（私钥只在 update-signer 的内存里，跑完就没了）。每种情况用自己的 Bundle ID、端口和目录，
# 同时跑；不碰「应用程序」里装的那份，也不碰它的设置和授权。跑完清掉进程、设置和文件。
#
#   good      正常更新
#   wait      下载好了但用户正忙：先不换，忙完再装
#   quit      等的时候 App 退出了：什么都不换，临时文件清掉
#   broken    新版一打开就退出：要换回旧版
#   late      新版启动到最后一步才崩：要换回旧版
#   hang      新版启动时卡住：旧版先留着；用户强制退出它以后，换回旧版
#   replaced  新版卡住时，用户自己装了另一个版本：不动它
#   tampered  安装包改过一个字节：不装
#   wrongkey  别人的密钥签的：不下载
#   downgrade 发布源给的是更低的版本：不下载
#   cut       下载到一半断了：不装
set -uo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
# 这个脚本 Tessera 和 Pictor 两个仓库里是同一份，App 名从 Info.plist 里取。
APP_NAME=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' Resources/Info.plist)
REPOSITORY=Alterwise/$(tr '[:upper:]' '[:lower:]' <<< "$APP_NAME")
SCRATCH=.build-xcode
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
ID_PREFIX="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Resources/Info.plist).updatetest.$$" # 每次运行不一样，同时跑两遍也不会串

swift build --scratch-path $SCRATCH --product $APP_NAME >/dev/null || exit 1
swift build --scratch-path $SCRATCH --product update-signer >/dev/null || exit 1
BIN=$(swift build --scratch-path $SCRATCH --show-bin-path)
ROOT=$(cd "$(mktemp -d)" && pwd -P)
# 三种坏掉的新版：broken 一进来就退出，late 启动完成时崩，hang 启动完成时卡住。
cat > "$ROOT/broken.m" <<'OBJC'
#import <AppKit/AppKit.h>
@interface Delegate : NSObject <NSApplicationDelegate>
@end
@implementation Delegate
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
#ifdef HANG
    for (;;) sleep(1);
#else
    _exit(1);
#endif
}
@end
int main(void) {
#ifdef AT_ONCE
    return 1;
#endif
    Delegate *delegate = [Delegate new];
    NSApplication.sharedApplication.delegate = delegate;
    [NSApp run];
    return 0;
}
OBJC
clang -fobjc-arc -framework AppKit -DAT_ONCE -o "$ROOT/app-broken" "$ROOT/broken.m" || exit 1
clang -fobjc-arc -framework AppKit -o "$ROOT/app-late" "$ROOT/broken.m" || exit 1
clang -fobjc-arc -framework AppKit -DHANG -o "$ROOT/app-hang" "$ROOT/broken.m" || exit 1

cat > "$ROOT/server.py" <<'PY'
# 照 GitHub 的样子跳转：latest → 具体版本 → 下载服务器。记下每个请求的请求头。
import http.server, pathlib, sys
root, repo, log, cut = pathlib.Path(sys.argv[1]), sys.argv[2], open(sys.argv[3], "a", buffering=1), sys.argv[4] == "cut"
latest = (root / "latest").read_text().strip()
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        log.write(self.path + " | " + " | ".join(f"{k}: {v}" for k, v in self.headers.items()) + "\n")
        if self.path == f"/{repo}/releases/latest/download/update.json":
            return self.go(f"/{repo}/releases/download/v{latest}/update.json")
        if self.path.startswith(f"/{repo}/releases/download/v"):
            return self.go("/assets/" + self.path.split("/v", 1)[1])
        file = root / self.path.removeprefix("/assets/")
        if not self.path.startswith("/assets/") or not file.is_file():
            return self.send_error(404)
        data = file.read_bytes()
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data[: len(data) // 2] if cut and file.suffix == ".zip" else data)
    def go(self, path):
        self.send_response(302)
        self.send_header("Location", path)
        self.send_header("Content-Length", "0")
        self.end_headers()
    def log_message(self, *_): pass
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
pathlib.Path(sys.argv[5]).write_text(str(server.server_port))
server.serve_forever()
PY

# make_app <位置> <版本> <Bundle ID> <主程序>
make_app() {
    mkdir -p "$1/Contents/MacOS" "$1/Contents/Resources"
    cp "$4" "$1/Contents/MacOS/$APP_NAME"
    sed -e "s/__VERSION__/$2/" -e "s/__BUILD__/1/" Resources/Info.plist > "$1/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $3" -c "Delete :CFBundleURLTypes" \
        -c "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true" "$1/Contents/Info.plist" 2>/dev/null
    cp Resources/AppIcon.icns "$1/Contents/Resources/"
    cp -R Resources/*.lproj "$1/Contents/Resources/"
    codesign --force --options runtime --timestamp=none --sign - --requirements "=designated => identifier \"$3\"" "$1" 2>/dev/null
}
version_of() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist"; }
requirement_of() { codesign -d -r- "$1" 2>/dev/null; }
# 从这个位置跑起来的 App 的进程号（不算 --finish-update 的助手）。
pid_of() { ps -axo pid=,command= | APP_PATH="$1/Contents/MacOS/$APP_NAME" awk 'index($0, ENVIRON["APP_PATH"]) && !/--finish-update/ { print $1 }'; }

run_case() {
    local name=$1 dir="$ROOT/$1" id="$ID_PREFIX.$1" new=9.0.1 binary="$BIN/$APP_NAME" failures=0
    local app="$dir/Applications/$APP_NAME.app"
    [[ $name == downgrade ]] && new=8.0.0
    [[ $name == broken || $name == late || $name == hang ]] && binary="$ROOT/app-$name"
    [[ $name == replaced ]] && binary="$ROOT/app-hang"
    mkdir -p "$dir/feed/$new" "$dir/new"
    make_app "$app" 9.0.0 "$id" "$BIN/$APP_NAME"
    make_app "$dir/new/$APP_NAME.app" "$new" "$id" "$binary"
    local zip="$dir/feed/$new/$APP_NAME-$new.zip" key
    ditto -c -k --sequesterRsrc --keepParent "$dir/new/$APP_NAME.app" "$zip"
    key=$("$BIN/update-signer" test-feed "$dir/feed" "$dir/new/$APP_NAME.app" "$zip")
    [[ $name == wrongkey ]] && key=$("$BIN/update-signer" test-feed "$dir/unused" "$dir/new/$APP_NAME.app" "$zip")
    [[ $name == tampered ]] && printf '\x5a' | dd of="$zip" bs=1 seek=100000 conv=notrunc 2>/dev/null
    echo "$new" > "$dir/feed/latest"
    python3 "$ROOT/server.py" "$dir/feed" "$REPOSITORY" "$dir/requests.log" "$name" "$dir/port" &
    local server=$!
    for _ in $(seq 100); do [[ -s "$dir/port" ]] && break; sleep 0.1; done

    defaults write "$id" update.debug.base "http://127.0.0.1:$(cat "$dir/port")"
    defaults write "$id" update.debug.publicKey "$key"
    defaults write "$id" updatetest.setting -float 12
    [[ $name == wait || $name == quit ]] && defaults write "$id" update.debug.hold -bool true
    local requirement; requirement=$(requirement_of "$app")
    open -n -g "$app"
    local old=""
    for _ in $(seq 300); do old=$(pid_of "$app"); [[ -n $old ]] && break; sleep 0.1; done

    # 每种情况走到终点的样子。
    local version=9.0.0 phase
    case $name in
        good|wait) version=9.0.1; phase="" ;;
        quit) phase=waiting ;;
        replaced) version=9.0.2; phase=installing ;;
        broken|late|hang) phase="failed(AppUpdater.UpdateError.launchFailed)" ;;
        tampered) phase="failed(AppUpdater.UpdateError.hashMismatch)" ;;
        wrongkey) phase="checkFailed(AppUpdater.UpdateError.badSignature)" ;;
        downgrade) phase="idle" ;;
        cut) phase="failed(AppUpdater.UpdateError.interrupted)" ;;
    esac
    expect() { if [[ "$2" == "$3" ]]; then echo "  [$name] 对：$1"; else echo "  [$name] 错：$1，应该是「$3」，实际是「$2」"; failures=$((failures + 1)); fi; }
    if [[ $name == wait || $name == quit ]]; then
        for _ in $(seq 120); do [[ $(defaults read "$id" update.debug.phase 2>/dev/null) == waiting ]] && break; sleep 0.25; done
        sleep 2
        expect "用户忙的时候没换" "$(version_of "$app") $(pid_of "$app")" "9.0.0 $old"
        expect "助手在等" "$(pgrep -f -- "--finish-update $dir/" | wc -l | tr -d ' ')" 1
        if [[ $name == wait ]]; then defaults delete "$id" update.debug.hold; else kill "$old"; fi
    fi
    if [[ $name == hang || $name == replaced ]]; then
        local stuck=""
        for _ in $(seq 120); do
            [[ $(version_of "$app") == 9.0.1 && -n $(pid_of "$app") ]] && break; sleep 0.25
        done
        sleep 3 # 等旧版退干净，剩下的就是卡住的新版
        stuck=$(pid_of "$app")
        expect "卡住的是新版" "$(version_of "$app") $(pid_of "$app")" "9.0.1 $stuck"
        expect "卡住时旧版还留着" "$([[ -d $(defaults read "$id" update.debug.workspace) ]] && echo yes)" yes
        expect "助手在等" "$(pgrep -f -- "--finish-update $dir/" | wc -l | tr -d ' ')" 1
        if [[ $name == replaced ]]; then rm -rf "$app"; make_app "$app" 9.0.2 "$id" "$BIN/$APP_NAME"; fi
        kill -9 "$stuck"
    fi
    local now="" running=""
    for _ in $(seq 180); do
        now=$(defaults read "$id" update.debug.phase 2>/dev/null)
        running=$(pid_of "$app")
        if [[ $name == quit || $name == replaced ]]; then
            [[ -z $running ]] && break
        elif [[ $name == good || $name == wait ]]; then
            [[ -n $running && $(version_of "$app") == 9.0.1 ]] && ! defaults read "$id" update.pendingVersion >/dev/null 2>&1 && break
        else
            [[ $now == "$phase" && -n $running ]] && break
        fi
        sleep 0.25
    done
    # 助手进程收尾（删临时目录）。
    for _ in $(seq 40); do pgrep -f -- "--finish-update .*$dir/" >/dev/null || break; sleep 0.25; done

    [[ $name == good || $name == wait ]] || expect "走到的步骤" "$now" "$phase"
    expect "磁盘上的版本" "$(version_of "$app")" "$version"
    expect "签名完整" "$(codesign --verify --strict "$app" 2>&1)" ""
    expect "指定要求没变" "$(requirement_of "$app")" "$requirement"
    expect "正在运行的个数" "$(pid_of "$app" | wc -l | tr -d ' ')" "$([[ $name == quit || $name == replaced ]] && echo 0 || echo 1)"
    case $name in
        quit|replaced) ;;
        good|wait|broken|late|hang) expect "启动过几次" "$(defaults read "$id" update.debug.launches)" 2 ;;
        *) expect "启动过几次" "$(defaults read "$id" update.debug.launches)" 1 ;;
    esac
    case $name in
        wrongkey|downgrade) expect "没去下载安装包" "$(grep -c '\.zip' "$dir/requests.log")" 0 ;;
    esac
    [[ $name == broken || $name == late || $name == hang ]] && expect "记下了起不来的版本" "$(defaults read "$id" update.failedVersion 2>/dev/null)" 9.0.1
    expect "原来的设置还在" "$(defaults read "$id" updatetest.setting)" 12
    case $name in
        good|wait|quit|broken|late|hang|replaced|tampered|cut)
            local workspace; workspace=$(defaults read "$id" update.debug.workspace 2>/dev/null)
            expect "用过临时目录，用完清掉了" "$([[ -n $workspace && ! -e $workspace ]] && echo yes)" yes ;;
    esac
    expect "助手进程退出了" "$(pgrep -f -- "--finish-update .*$dir/")" ""
    expect "请求头里没有多余信息" "$(sed 's/^[^|]*| //' "$dir/requests.log" | tr '|' '\n' | sed -E 's/^ +| +$//g; s/^Host: .*/Host/' | sort -u | paste -sd'|' -)" \
        "Accept-Encoding: gzip, deflate|Accept-Language: en|Accept: */*|Connection: keep-alive|Host|User-Agent: UpdateCheck/1.0"

    pid_of "$app" | xargs kill 2>/dev/null
    kill $server 2>/dev/null
    for _ in $(seq 20); do [[ -z $(pid_of "$app") ]] && break; sleep 0.1; done
    defaults delete "$id" 2>/dev/null
    rm -f "$HOME/Library/Preferences/$id.plist"
    "$LSREGISTER" -u "$app" 2>/dev/null; "$LSREGISTER" -u "$dir/new/$APP_NAME.app" 2>/dev/null
    echo $failures > "$dir/failures"
}

CASES=(${@:-good wait quit broken late hang replaced tampered wrongkey downgrade cut})
for name in "${CASES[@]}"; do run_case "$name" > "$ROOT/$name.log" 2>/dev/null & done
wait
total=0
for name in "${CASES[@]}"; do
    cat "$ROOT/$name.log"
    total=$((total + $(cat "$ROOT/$name/failures" 2>/dev/null || echo 1)))
done
rm -rf "$ROOT"
if [[ $total -gt 0 ]]; then echo "==> $total 处不对。"; exit 1; fi
echo "==> ${#CASES[@]} 种情况都对。"
