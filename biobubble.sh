#!/usr/bin/env bash
#
# biobubble.sh：biobubble 工具箱的主脚本，管理 scripts/ 里的安装和配置脚本。
#
# 新机器上安装（只需 bash 和 curl）：
#   bash <(curl -fsSL https://raw.githubusercontent.com/OWNER/REPO/main/biobubble.sh)
#   在末尾加脚本名，装好后直接运行它，例如末尾加 micromamba。
#
# 用法：
#   biobubble                  在终端里打开菜单；不在终端里（如管道）时列出脚本
#   biobubble help             列出所有脚本
#   biobubble <脚本> [参数]    运行 scripts/<脚本>.sh，参数原样传给它
#   biobubble help <脚本>      显示脚本开头的说明
#   biobubble update           更新工具箱
#
# 新增脚本：把 <名字>.sh 放进 scripts/，开头写一行“# 说明：一句话”。
#
# 可用环境变量覆盖的设置：
#   BB_REPO    GitHub 仓库，格式为 用户名/仓库名
#   BB_BRANCH  分支，默认 main
#   BB_HOME    安装目录，默认 ~/.local/share/biobubble
#   BIN_DIR    biobubble 命令所在目录，默认 ~/.local/bin
#   NO_COLOR   设置为任意值时，菜单不显示颜色
#
# 只用 bash 3.2 支持的写法，新 Mac 上也能直接运行。
# 全部代码在函数里，最后一行才调用 main，下载到一半断网时不会执行半截脚本。
#

# 设置 ----

[ -n "${BASH_VERSION:-}" ] || { echo "# 错误：本脚本要用 bash 运行" >&2; exit 1; }
set -euo pipefail

BB_REPO="${BB_REPO:-OWNER/REPO}"
BB_BRANCH="${BB_BRANCH:-main}"
BB_HOME="${BB_HOME:-$HOME/.local/share/biobubble}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
BB_GIT="${BB_GIT:-https://github.com/$BB_REPO.git}"
BB_TARBALL="${BB_TARBALL:-https://github.com/$BB_REPO/archive/refs/heads/$BB_BRANCH.tar.gz}"

msg()  { printf '# %s\n' "$*"; }
warn() { printf '# 注意：%s\n' "$*" >&2; }
die()  { printf '# 错误：%s\n' "$*" >&2; exit 1; }

# 菜单颜色。输出不是终端或设置了 NO_COLOR 时不用颜色，免得日志里出现控制字符。
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_LOGO=$'\033[94m' C_LINE=$'\033[36m' C_BOLD=$'\033[1m' C_DIM=$'\033[2m' C_OFF=$'\033[0m'
else
  C_LOGO="" C_LINE="" C_BOLD="" C_DIM="" C_OFF=""
fi

# 安装和更新 ----

# 找到本脚本所在的目录。
# 通过 ~/.local/bin/biobubble 这类链接调用时，顺着链接找到真实位置。
find_root() {
  local src="${BASH_SOURCE[0]}" dir
  while [ -L "$src" ]; do
    dir="$(cd -P "$(dirname "$src")" && pwd)"
    src="$(readlink "$src")"
    case "$src" in /*) ;; *) src="$dir/$src" ;; esac
  done
  cd -P "$(dirname "$src")" 2>/dev/null && pwd
}

# 判断能不能用 git。
# macOS 没装命令行工具时，git 只是一个会弹出安装窗口的空壳，不能用。
has_git() {
  command -v git >/dev/null || return 1
  [ "$(uname -s)" != Darwin ] || xcode-select -p >/dev/null 2>&1
}

# 把工具箱下载到目录 $1。
# 优先用 git clone，以后能 git pull 更新；没有 git 时下载压缩包。
fetch() {
  [ "$BB_REPO" != OWNER/REPO ] || die "还没有设置 GitHub 仓库，修改脚本开头的 BB_REPO 后再运行"
  if has_git; then
    git clone -q --depth 1 -b "$BB_BRANCH" "$BB_GIT" "$1" || die "git clone 失败：$BB_GIT"
  else
    mkdir -p "$1"
    curl -fsSL --retry 3 "$BB_TARBALL" | tar -xz --strip-components 1 -C "$1" \
      || die "下载失败，检查网络能否访问 $BB_TARBALL"
  fi
}

# 从 curl 运行时安装自己：装到 BB_HOME，建 biobubble 命令，再把参数交给装好的脚本。
install_self() {
  if [ -d "$BB_HOME/scripts" ]; then
    msg "已安装在 $BB_HOME，改为更新"
    bash "$BB_HOME/biobubble.sh" update
  else
    msg "安装到 $BB_HOME"
    mkdir -p "$(dirname "$BB_HOME")"
    fetch "$BB_HOME.tmp.$$"
    mv "$BB_HOME.tmp.$$" "$BB_HOME"
  fi
  mkdir -p "$BIN_DIR"
  ln -sf "$BB_HOME/biobubble.sh" "$BIN_DIR/biobubble"
  msg "已建命令 $BIN_DIR/biobubble"
  case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) warn "$BIN_DIR 还不在 PATH 里，暂时用完整路径运行。运行 micromamba 脚本后，新开终端即可直接用 biobubble" ;;
  esac
  echo
  exec bash "$BB_HOME/biobubble.sh" "$@"
}

update() {
  if [ -d "$ROOT/.git" ]; then
    git -C "$ROOT" pull -q --ff-only || die "git pull 失败，到 $ROOT 里运行 git status 查看原因"
  elif [ "$ROOT" = "$BB_HOME" ]; then
    # 压缩包安装的没有 git，下载新版后整体替换。
    # 用改名替换，正在运行的旧脚本读的仍是原来的文件。
    fetch "$ROOT.new.$$"
    mv "$ROOT" "$ROOT.old.$$"
    mv "$ROOT.new.$$" "$ROOT"
    rm -rf "$ROOT.old.$$"
  else
    die "$ROOT 既不是 git 仓库，也不是安装目录，不能自动更新"
  fi
  msg "已更新：$ROOT"
}

# 列出和显示脚本 ----

# 取脚本开头“# 说明：”那一行的内容，读到就停（q）。
# 不用 | head：head 提前退出时 sed 会收到 SIGPIPE，在 pipefail 下整条命令算失败。
describe() { sed -n '/^# 说明：/{s/^# 说明：//;p;q;}' "$1"; }

list() {
  local f
  echo "用法：biobubble <脚本> [参数]，biobubble help <脚本>，biobubble update"
  echo
  echo "可用脚本："
  for f in "$ROOT"/scripts/*.sh; do
    [ -f "$f" ] || continue
    printf '  %-16s %s\n' "$(basename "$f" .sh)" "$(describe "$f")"
  done
}

script_path() {
  local name="${1%.sh}"
  case "$name" in "" | */*) die "脚本名不合法：$1" ;; esac
  [ -f "$ROOT/scripts/$name.sh" ] || die "没有这个脚本：$name。运行 biobubble 查看可用脚本"
  echo "$ROOT/scripts/$name.sh"
}

# 显示脚本开头的整段注释，跳过 #! 那一行。
show_help() {
  awk 'NR == 1 && /^#!/ { next }
       /^#/ { sub(/^# ?/, ""); print; next }
       { exit }' "$(script_path "$1")"
}

# 交互菜单 ----

# 字符画由 pyfiglet 的 big_money-ne 字体生成，宽 78 列，80 列的终端放得下。
banner() {
  printf '%s' "$C_LOGO"
  cat <<'EOF'
 /$$       /$$           /$$                 /$$       /$$       /$$
| $$      |__/          | $$                | $$      | $$      | $$
| $$$$$$$  /$$  /$$$$$$ | $$$$$$$  /$$   /$$| $$$$$$$ | $$$$$$$ | $$  /$$$$$$
| $$__  $$| $$ /$$__  $$| $$__  $$| $$  | $$| $$__  $$| $$__  $$| $$ /$$__  $$
| $$  \ $$| $$| $$  \ $$| $$  \ $$| $$  | $$| $$  \ $$| $$  \ $$| $$| $$$$$$$$
| $$  | $$| $$| $$  | $$| $$  | $$| $$  | $$| $$  | $$| $$  | $$| $$| $$_____/
| $$$$$$$/| $$|  $$$$$$/| $$$$$$$/|  $$$$$$/| $$$$$$$/| $$$$$$$/| $$|  $$$$$$$
|_______/ |__/ \______/ |_______/  \______/ |_______/ |_______/ |__/ \_______/
EOF
  printf '%s\n' "$C_OFF"
}

line() { printf '%s%s%s\n' "$C_LINE" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" "$C_OFF"; }

pause() { echo; read -r -p "  按回车键返回菜单" _ || true; }

# 版本取自 git 的最新提交。压缩包安装的没有 git 信息，不显示版本。
version() {
  [ -d "$ROOT/.git" ] && git -C "$ROOT" log -1 --format='%h  %cd' --date=short 2>/dev/null || true
}

menu() {
  local names=() descs=() f n choice answer
  for f in "$ROOT"/scripts/*.sh; do
    [ -f "$f" ] || continue
    names+=("$(basename "$f" .sh)")
    descs+=("$(describe "$f")")
  done

  while true; do
    printf '\033[2J\033[H'
    banner
    printf '%s生信工作环境部署工具%s  %s%s%s\n\n' "$C_BOLD$C_LOGO" "$C_OFF" "$C_DIM" "$(version)" "$C_OFF"
    line
    printf '  %s选择要运行的脚本%s\n' "$C_BOLD" "$C_OFF"
    line
    echo
    for ((n = 0; n < ${#names[@]}; n++)); do
      printf '  [%d] %-14s %s\n' $((n + 1)) "${names[n]}" "${descs[n]}"
    done
    echo
    echo "  [u] 更新工具箱"
    echo "  [0] 退出"
    echo
    read -r -p "  输入选项：" choice || exit 0

    case "$choice" in
      0 | q) exit 0 ;;
      u) ( update ) || true; pause ;;
      *)
        if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le ${#names[@]} ]; then
          n="${names[choice - 1]}"
          echo; line; show_help "$n"; line; echo
          read -r -p "  运行 $n 吗？[y/N] " answer || answer=""
          case "$answer" in
            y | Y) bash "$ROOT/scripts/$n.sh" || warn "$n 出错退出" ;;
            *) echo "  已取消" ;;
          esac
        else
          warn "没有这个选项：$choice"
        fi
        pause ;;
    esac
  done
}

# 命令分发 ----

main() {
  ROOT="$(find_root || true)"
  if [ ! -d "$ROOT/scripts" ]; then
    install_self "$@"
  fi
  case "${1:-}" in
    "")
      # 键盘输入和屏幕输出都是终端时才开菜单，
      # 用 curl | bash 运行或输出到管道时只列出脚本。
      if [ -t 0 ] && [ -t 1 ]; then menu; else list; fi ;;
    help | -h | --help)
      if [ $# -ge 2 ]; then show_help "$2"; else list; fi ;;
    update) update ;;
    *)
      local f
      f="$(script_path "$1")"
      shift
      exec bash "$f" "$@" ;;
  esac
}

main "$@"
