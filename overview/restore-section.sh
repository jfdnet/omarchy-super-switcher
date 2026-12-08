#!/usr/bin/env bash
# Omarchy Super Switcher 的服务销毁后由 ConfigBinds.qml 调用。宿主热重载会立刻重建
# 服务并重写同一节, 所以稍等后再确认: 只有插件确实不再启用时, 才清空本插件生成的
# 配置节并重载 Hyprland 配置。路径全部经参数传入, 目标文件用同目录临时文件原子替换
# (rename 不会跟随符号链接)。
#
# 用法: restore-section.sh <section-dir> <section-file>
set -eu

dir=$1
target=$2

# 测试时可设为 0
sleep "${SUPER_SWITCHER_RESTORE_DELAY:-3}"

if omarchy-shell shell listPlugins 2>/dev/null |
  jq -e 'any(.[]; .id == "io.github.jfdnet.super-switcher" and .enabled)' >/dev/null 2>&1; then
  exit 0
fi

mkdir -p -- "$dir"
tmp=$(mktemp -- "$dir/.restore.XXXXXX")
trap 'rm -f -- "$tmp"' EXIT
# 与 ConfigBinds.qml 的 emptySource 保持一致
printf '%s\n' '-- Omarchy Super Switcher: no bindings in this section.' > "$tmp"
mv -f -- "$tmp" "$target"
trap - EXIT
hyprctl reload
