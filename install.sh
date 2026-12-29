#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -m)" != arm64 ]] || ! xcrun --find swiftc >/dev/null 2>&1; then
    echo '需要 Apple Silicon 和 Apple 命令行工具。请先运行 xcode-select --install。' >&2
    exit 1
fi
version="$(sw_vers -productVersion)"
if ! awk -F. '{exit !($1 > 14 || ($1 == 14 && $2 >= 4))}' <<< "$version"; then
    echo '需要 macOS 14.4 或以上版本。' >&2
    exit 1
fi
target=/Applications/小米麦.app
if [[ -e "$target" || -L "$target" ]]; then
    echo "检测到 ${target}，已保留原版及其设置。更新方法请见 README。"
else
    temp="$(mktemp -d "${TMPDIR:-/tmp}/xiaomimic-install.XXXXXXXX")"
    ./build.sh "$temp/小米麦.app"
    if [[ ! -w /Applications ]]; then
        echo "请在 Finder 中将小米麦拖入应用程序，再重新运行 ./install.sh"
        open -R "$temp/小米麦.app"
        exit 1
    fi
    mv -n "$temp/小米麦.app" "$target"
fi
codesign --verify --strict "$target"
driver=/Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver
if [[ ! -e "$driver" && ! -L "$driver" && ! -e "$HOME/Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver" ]]; then
    echo '未检测到虚拟麦克风。按键仍可使用，语音输入需要安装驱动。'
    if [[ -t 0 ]] && read -r -p '是否下载指定版本的开源驱动源码，本机编译并打开系统安装器？[y/N] ' answer && [[ "$answer" == [Yy] ]]; then
        ./scripts/driver.sh
        open "$PWD/build/MiRemoteV2ch.pkg"
        echo '安装完成后请重启 Mac，并从「应用程序」打开「小米麦」。'
        exit 0
    fi
fi
open "$target"
echo '请按 README 配对遥控器，允许蓝牙、输入监控和辅助功能，配置豆包输入法。'
