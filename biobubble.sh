#!/usr/bin/env bash
#
# biobubble.sh：biobubble 工具箱的主脚本，管理 scripts/ 里的安装和配置脚本。
#
# 新机器上安装（只需 bash 和 curl）：
#   bash <(curl -fsSL https://raw.githubusercontent.com/BitHolly/biobox/main/biobubble.sh)
#   在末尾加脚本名，装好后直接运行它，例如末尾加 micromamba。
#   biobubble 命令所在的目录不在 PATH 里时，安装会在登录 shell 的配置文件里加一行，把它加进 PATH。
#
# 用法：
#   biobubble                  在终端里打开菜单；不在终端里（如管道）时列出脚本
#   biobubble help             列出所有脚本
#   biobubble <脚本> [参数]    运行 scripts/<脚本>.sh，参数原样传给它
#   biobubble help <脚本>      显示脚本开头的说明
#   biobubble uninstall <脚本> 卸载这个脚本装的东西
#   biobubble update           更新工具箱
#
# 新增脚本：把 <名字>.sh 放进 scripts/，开头写一行“# 说明：一句话”。
# 再写一行“# 分类：板块名”，菜单按板块分组；没写的归到“其他”。
# 菜单里运行脚本前，显示开头注释里除“说明”“卸载”“分类”“用法：”“环境变量：”以外的部分。
# 支持卸载的脚本再写一行“# 卸载：一句话”，并处理 --uninstall 和 --status 参数。
# --status 用退出码回答装没装（0 表示已安装），卸载菜单靠它把没装的显示成暗色。
#
# 可用环境变量覆盖的设置：
#   BB_REPO    GitHub 仓库，格式为 用户名/仓库名
#   BB_BRANCH  分支，默认 main
#   BB_HOME    安装目录，默认 ~/.local/share/biobubble
#   BIN_DIR    biobubble 命令所在目录，默认 ~/.local/bin
#   BB_GIT     git clone 的地址，默认由 BB_REPO 拼出，换用镜像时覆盖
#   BB_TARBALL 压缩包的地址，默认由 BB_REPO 和 BB_BRANCH 拼出，换用镜像时覆盖
#   NO_COLOR   设置为任意值时，菜单不显示颜色
#
# 只用 bash 3.2 支持的写法，新 Mac 上也能直接运行。
# 全部代码在函数里，最后一行才调用 main，下载到一半断网时不会执行半截脚本。
#

# 设置 ----

[ -n "${BASH_VERSION:-}" ] || { echo "# 错误：本脚本要用 bash 运行" >&2; exit 1; }
set -euo pipefail

BB_REPO="${BB_REPO:-BitHolly/biobox}"
BB_BRANCH="${BB_BRANCH:-main}"
BB_HOME="${BB_HOME:-$HOME/.local/share/biobubble}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
BB_GIT="${BB_GIT:-https://github.com/$BB_REPO.git}"
BB_TARBALL="${BB_TARBALL:-https://github.com/$BB_REPO/archive/refs/heads/$BB_BRANCH.tar.gz}"

# 颜色只在终端里用，设置 NO_COLOR 时关闭，免得日志里出现控制字符。
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_LOGO=$'\033[94m' C_LINE=$'\033[36m' C_BOLD=$'\033[1m' C_DIM=$'\033[2m'
  C_WARN=$'\033[33m' C_ERR=$'\033[1;31m' C_OFF=$'\033[0m'
else
  C_LOGO="" C_LINE="" C_BOLD="" C_DIM="" C_WARN="" C_ERR="" C_OFF=""
fi

msg()  { printf '# %s\n' "$*"; }
warn() { printf '%s# 注意：%s%s\n' "$C_WARN" "$*" "$C_OFF" >&2; }
die()  { printf '%s# 错误：%s%s\n' "$C_ERR" "$*" "$C_OFF" >&2; exit 1; }

# 安装和更新 ----

# 找到本脚本所在的目录。
# 通过 ~/.local/bin/biobubble 这类链接调用时，顺着链接找到真实位置。
# 从 curl 运行时没有脚本文件：curl | bash 时 BASH_SOURCE 是空的，
# bash <(curl ...) 时它是一个管道。这两种情况都返回失败，由 main 转去安装。
find_root() {
  local src="${BASH_SOURCE[0]:-}" dir
  [ -f "$src" ] || return 1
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

# 解压成功不代表内容完整。空目录下的 *.sh 不会展开，也会在文件检查时失败。
validate_release() {
  local dir="$1" f
  [ -d "$dir/scripts" ] && [ ! -L "$dir/scripts" ] || return 1
  for f in "$dir/biobubble.sh" "$dir"/scripts/*.sh; do
    [ -f "$f" ] && [ -s "$f" ] && [ ! -L "$f" ] && bash -n "$f" || return 1
  done
}

# 把工具箱下载到目录 $1。
# 优先用 git clone，以后能 git pull 更新；没有 git 时下载压缩包。
# 失败时删掉下载到一半的目录。
fetch() {
  if has_git; then
    git clone -q --depth 1 -b "$BB_BRANCH" "$BB_GIT" "$1" \
      || { rm -rf "$1"; die "git clone 失败：$BB_GIT"; }
  else
    mkdir -p "$1"
    curl -fsSL --retry 3 "$BB_TARBALL" | tar -xz --strip-components 1 -C "$1" \
      || { rm -rf "$1"; die "下载失败，检查网络能否访问 $BB_TARBALL"; }
  fi
  validate_release "$1" || { rm -rf "$1"; die "新版文件缺失或语法错误，已停止安装或更新"; }
}

# 把 BIN_DIR 加进 PATH：在登录 shell 的配置文件里写一行，新开的终端就能直接用 biobubble。
# 这一行先判断目录在不在 PATH 里，几个配置文件都读到时也不会重复添加。
# 文件里已有这一行时不再写。登录 shell 不是 bash 或 zsh 时不写，返回失败。
add_to_path() {
  local line files f
  line="case \":\$PATH:\" in *\":$BIN_DIR:\"*) ;; *) export PATH=\"$BIN_DIR:\$PATH\" ;; esac"
  case "$(basename "${SHELL:-}")" in
    zsh) files=("$HOME/.zshrc") ;;
    bash)
      files=("$HOME/.bashrc")
      # macOS 的终端每次打开都是登录 shell，只读 ~/.bash_profile；
      # Linux 上有 ~/.bash_profile 时，登录 shell 也只读它。
      if [ "$(uname -s)" = Darwin ] || [ -f "$HOME/.bash_profile" ]; then
        files+=("$HOME/.bash_profile")
      fi ;;
    *) return 1 ;;
  esac
  for f in "${files[@]}"; do
    grep -qxF "$line" "$f" 2>/dev/null \
      || printf '\n# biobubble：把命令所在的目录加进 PATH\n%s\n' "$line" >> "$f"
  done
}

# 从 curl 运行时安装自己：装到 BB_HOME，建 biobubble 命令并把它所在的目录加进 PATH，
# 再把参数交给装好的脚本。
install_self() {
  # BIN_DIR 会写进 shell 配置，必须是绝对路径。
  case "$BIN_DIR" in /*) ;; *) die "BIN_DIR 要写绝对路径，现在是：$BIN_DIR" ;; esac
  # 命令是指向 BB_HOME 的链接，写成相对路径时链接会指错地方。
  case "$BB_HOME" in /*) ;; *) die "BB_HOME 要写绝对路径，现在是：$BB_HOME" ;; esac
  if [ -d "$BB_HOME/scripts" ]; then
    msg "已安装在 ${BB_HOME}，改为更新"
    bash "$BB_HOME/biobubble.sh" update
  elif [ -e "$BB_HOME" ]; then
    die "$BB_HOME 已存在，但里面不是工具箱。确认不再需要后删除它，或用 BB_HOME 换一个目录"
  else
    local stage
    msg "安装到 $BB_HOME"
    mkdir -p "$(dirname "$BB_HOME")"
    stage="$(mktemp -d "$BB_HOME.tmp.XXXXXXXX")" || die "无法创建安装临时目录"
    fetch "$stage"
    mv "$stage" "$BB_HOME" || { rm -rf "$stage"; die "没能建立安装目录 $BB_HOME"; }
  fi
  mkdir -p "$BIN_DIR"
  ln -sf "$BB_HOME/biobubble.sh" "$BIN_DIR/biobubble"
  msg "已建立命令：$BIN_DIR/biobubble"
  case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *)
      # 配置文件不声不响地改，只提醒一句当前终端里怎么用。
      if add_to_path; then
        warn "$BIN_DIR 还不在 PATH 里，暂时用完整路径运行，新开终端即可直接用 biobubble"
      else
        warn "$BIN_DIR 还不在 PATH 里，暂时用完整路径运行。运行 micromamba 或 miniconda 脚本后，新开终端即可直接用 biobubble"
      fi ;;
  esac
  echo
  exec bash "$BB_HOME/biobubble.sh" "$@"
}

update() {
  local stage target
  if [ -d "$ROOT/.git" ]; then
    # 固定并验证即将合并的提交，避免检查和更新之间远端又有变化。
    git -C "$ROOT" fetch -q || die "git fetch 失败，未更新"
    target="$(git -C "$ROOT" rev-parse --verify '@{upstream}^{commit}')" || die "找不到上游分支"
    stage="$(mktemp -d)" || die "无法创建验证目录"
    if ! git -C "$ROOT" archive "$target" | tar -xf - -C "$stage" || ! validate_release "$stage"; then
      rm -rf "$stage"
      die "无法验证上游版本，未更新"
    fi
    rm -rf "$stage"
    git -C "$ROOT" merge -q --ff-only "$target" || die "更新失败，到 $ROOT 里运行 git status 查看原因"
  elif [ "$ROOT" -ef "$BB_HOME" ]; then
    # 压缩包安装的没有 git，下载新版后整体替换。
    # 用 -ef 比较：ROOT 是解析过链接的路径，BB_HOME 的路径里可能有链接。
    # 用改名替换，正在运行的旧脚本读的仍是原来的文件。
    # 每一步都自己检查成败：菜单在 if 的条件里调用 update，这时 set -e 不起作用，
    # 命令失败了也会接着往下执行。
    stage="$(mktemp -d "$ROOT.new.XXXXXXXX")" || die "无法创建更新临时目录"
    fetch "$stage"
    if ! mv "$ROOT" "$ROOT.old.$$"; then
      rm -rf "$stage"
      die "没能移开旧版本 ${ROOT}，没有更新"
    fi
    if ! mv "$stage" "$ROOT"; then
      # 换不上新版本，把旧版本放回去。
      mv "$ROOT.old.$$" "$ROOT" \
        || die "更新失败，旧版本也没能放回去。把 $ROOT.old.$$ 改名为 $ROOT 即可恢复"
      rm -rf "$stage"
      die "没能换上新版本，已恢复旧版本，没有更新"
    fi
    rm -rf "$ROOT.old.$$"
  else
    die "$ROOT 既不是 git 仓库，也不是安装目录，不能自动更新"
  fi
  msg "已更新：$ROOT"
}

# 列出和显示脚本 ----

# 取脚本开头“# 字段：”那一行的内容，如 field 说明 xxx.sh，读到就停（q）。
# 不用 | head：head 提前退出时 sed 会收到 SIGPIPE，在 pipefail 下整条命令算失败。
field() { sed -n "/^# $1：/{s/^# $1：//;p;q;}" "$2"; }

# 菜单和列表里的脚本顺序：先按 FIRST 排，其余按文件名排在后面。
FIRST="miniconda micromamba mirror jupyterlab jupyter-kernel"

# 菜单里板块的顺序，其余板块按出现的先后排在后面。板块名里不能有空格。
CATS_FIRST="环境部署 软件安装"

# 按上面的顺序把 scripts/ 里的脚本路径放进数组 SCRIPTS。
load_scripts() {
  local name f
  SCRIPTS=()
  for name in $FIRST; do
    if [ -f "$ROOT/scripts/$name.sh" ]; then SCRIPTS+=("$ROOT/scripts/$name.sh"); fi
  done
  for f in "$ROOT"/scripts/*.sh; do
    [ -f "$f" ] || continue
    case " $FIRST " in *" $(basename "$f" .sh) "*) continue ;; esac
    SCRIPTS+=("$f")
  done
}

list() {
  local f
  echo "用法："
  echo "  biobubble <脚本> [参数]      运行脚本"
  echo "  biobubble help <脚本>        查看脚本说明"
  echo "  biobubble uninstall <脚本>   卸载"
  echo "  biobubble update             更新工具箱"
  echo
  echo "可用脚本："
  load_scripts
  for f in "${SCRIPTS[@]}"; do
    printf '  %-16s %s\n' "$(basename "$f" .sh)" "$(field 说明 "$f")"
  done
}

script_path() {
  local name="${1%.sh}"
  case "$name" in "" | */*) die "脚本名不合法：$1" ;; esac
  [ -f "$ROOT/scripts/$name.sh" ] || die "没有这个脚本：${name}。运行 biobubble 查看可用脚本"
  echo "$ROOT/scripts/$name.sh"
}

# 显示脚本开头的整段注释，跳过 #! 那一行。
# 路径先存进变量：写成 awk ... "$(script_path "$1")" 时，脚本不存在也不会停下，
# awk 拿到空文件名，会一直等键盘输入。
show_help() {
  local f
  f="$(script_path "$1")"
  awk 'NR == 1 && /^#!/ { next }
       /^#/ { sub(/^# ?/, ""); print; next }
       { exit }' "$f"
}

# 菜单里运行脚本前显示的简介：开头注释里去掉“说明”“卸载”“分类”三行，
# 再去掉“用法：”和“环境变量：”两段，这两段用 biobubble help <脚本> 查看。
# 开头、结尾的空行不显示，连续的空行只显示一行。
show_intro() {
  local f
  f="$(script_path "$1")"
  awk 'NR == 1 && /^#!/ { next }
       !/^#/ { exit }
       { sub(/^# ?/, "") }
       /^(说明|卸载|分类)：/ { next }
       /^(用法|环境变量)：$/ { skip = 1; next }
       $0 == "" { skip = 0; if (shown) blank = 1; next }
       skip { next }
       { if (blank) print ""; blank = 0; shown = 1; print }' "$f"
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
  [ -d "$ROOT/.git" ] || return 0
  git -C "$ROOT" log -1 --format='版本 %h（%cd）' --date=short 2>/dev/null || true
}

# 判断 $1 是不是 1 到 $2 之间的编号。
# 只接受不以 0 开头的 1～3 位数字：08 这样的写法在数组下标里会被当成八进制数而报错。
is_choice() { [[ "$1" =~ ^[1-9][0-9]{0,2}$ ]] && [ "$1" -le "$2" ]; }

# 卸载的二级菜单，只列出开头写了“# 卸载：”的脚本。
# 装没装由脚本自己判断（--status 的退出码），没装的整行暗色。
# 同时写出“已安装”“未安装”：关掉颜色时也看得出来。
uninstall_menu() {
  local names=() notes=() states=() f n choice
  load_scripts
  for f in "${SCRIPTS[@]}"; do
    [ -n "$(field 卸载 "$f")" ] || continue
    names+=("$(basename "$f" .sh)")
    notes+=("$(field 卸载 "$f")")
    if bash "$f" --status > /dev/null 2>&1; then states+=(yes); else states+=(no); fi
  done
  echo; line
  printf '  %s选择要卸载的软件%s\n' "$C_BOLD" "$C_OFF"
  line; echo
  for ((n = 0; n < ${#names[@]}; n++)); do
    if [ "${states[n]}" = yes ]; then
      printf '  [%d] %-14s 已安装  %s\n' $((n + 1)) "${names[n]}" "${notes[n]}"
    else
      printf '  %s[%d] %-14s 未安装  %s%s\n' "$C_DIM" $((n + 1)) "${names[n]}" "${notes[n]}" "$C_OFF"
    fi
  done
  echo "  [0] 返回"
  echo
  read -r -p "  输入选项：" choice || return 0
  [ "$choice" = 0 ] && return 0
  if is_choice "$choice" ${#names[@]}; then
    bash "$ROOT/scripts/${names[choice - 1]}.sh" --uninstall || warn "${names[choice - 1]} 卸载没有完成"
  else
    warn "没有这个选项：$choice"
  fi
  pause
}

# 一个板块的二级菜单，列出这个板块里的脚本。
# 脚本名、说明和板块由 menu 放在数组 M_NAMES、M_DESCS 和 M_CATS 里。
category_menu() {
  local cat="$1" idx=() n choice name answer
  for ((n = 0; n < ${#M_NAMES[@]}; n++)); do
    if [ "${M_CATS[n]}" = "$cat" ]; then idx+=("$n"); fi
  done

  while true; do
    printf '\033[2J\033[H'
    line
    printf '  %s%s%s\n' "$C_BOLD" "$cat" "$C_OFF"
    line
    echo
    for ((n = 0; n < ${#idx[@]}; n++)); do
      printf '  [%d] %-14s %s\n' $((n + 1)) "${M_NAMES[idx[n]]}" "${M_DESCS[idx[n]]}"
    done
    echo
    echo "  [0] 返回"
    echo
    read -r -p "  输入选项：" choice || exit 0

    case "$choice" in
      0 | q) return 0 ;;
    esac
    if is_choice "$choice" ${#idx[@]}; then
      name="${M_NAMES[idx[choice - 1]]}"
      echo; line; show_intro "$name"; line; echo
      read -r -p "  运行 $name 吗？[y/N] " answer || answer=""
      case "$answer" in
        y | Y) bash "$ROOT/scripts/$name.sh" || warn "$name 没有正常结束" ;;
        *) echo "  已取消" ;;
      esac
    else
      warn "没有这个选项：$choice"
    fi
    pause
  done
}

menu() {
  local cats=() members=() f c n i choice
  M_NAMES=() M_DESCS=() M_CATS=()
  load_scripts
  for f in "${SCRIPTS[@]}"; do
    M_NAMES+=("$(basename "$f" .sh)")
    M_DESCS+=("$(field 说明 "$f")")
    c="$(field 分类 "$f")"
    M_CATS+=("${c:-其他}")
  done

  # 板块列表：先按 CATS_FIRST 排，其余按出现的先后。members 是每个板块里的脚本名。
  for c in $CATS_FIRST "${M_CATS[@]}"; do
    case " ${cats[*]:-} " in *" $c "*) continue ;; esac
    f=""
    for ((n = 0; n < ${#M_NAMES[@]}; n++)); do
      if [ "${M_CATS[n]}" = "$c" ]; then f="${f:+${f}、}${M_NAMES[n]}"; fi
    done
    if [ -n "$f" ]; then cats+=("$c"); members+=("$f"); fi
  done

  while true; do
    printf '\033[2J\033[H'
    banner
    printf '%s生信工作环境部署工具%s %s%s%s\n\n' "$C_BOLD$C_LOGO" "$C_OFF" "$C_DIM" "$(version)" "$C_OFF"
    line
    printf '  %s选择板块%s\n' "$C_BOLD" "$C_OFF"
    line
    echo
    for ((i = 0; i < ${#cats[@]}; i++)); do
      printf '  [%d] %s  %s%s%s\n' $((i + 1)) "${cats[i]}" "$C_DIM" "${members[i]}" "$C_OFF"
    done
    echo
    echo "  [x] 卸载"
    echo "  [u] 更新工具箱"
    echo "  [0] 退出"
    echo
    read -r -p "  输入选项：" choice || exit 0

    case "$choice" in
      0 | q) exit 0 ;;
      x) uninstall_menu ;;
      u)
        # update 放在子 shell 里，失败时只退出子 shell，菜单还在。
        # 更新成功后重新启动，菜单才用得上新版的代码和脚本列表。
        if ( update ); then
          pause
          exec bash "$ROOT/biobubble.sh"
        fi
        pause ;;
      *)
        if is_choice "$choice" ${#cats[@]}; then
          category_menu "${cats[choice - 1]}"
        else
          warn "没有这个选项：$choice"
          pause
        fi ;;
    esac
  done
}

# 命令分发 ----

main() {
  # 在安装、更新或卸载之前检查参数，避免错误命令也改动文件。
  case "${1:-}" in
    help | -h | --help) [ "$#" -le 2 ] || die "参数过多。用法：biobubble help [脚本]" ;;
    update) [ "$#" -eq 1 ] || die "update 不接受参数" ;;
    uninstall) [ "$#" -eq 2 ] || die "卸载时只指定一个脚本，例如：biobubble uninstall micromamba" ;;
    "") [ "$#" -eq 0 ] || die "脚本名不能为空" ;;
  esac
  ROOT="$(find_root || true)"
  if [ -z "$ROOT" ] || [ ! -d "$ROOT/scripts" ]; then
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
    uninstall)
      local s
      s="$(script_path "$2")"
      [ -n "$(field 卸载 "$s")" ] || die "$2 不支持卸载"
      exec bash "$s" --uninstall ;;
    *)
      local f
      f="$(script_path "$1")"
      shift
      exec bash "$f" "$@" ;;
  esac
}

main "$@"
