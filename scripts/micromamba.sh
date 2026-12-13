#!/usr/bin/env bash
#
# 说明：部署 Micromamba 工作环境（不创建分析环境）
# 卸载：删除 Micromamba 程序、全部环境和 bash 里的初始化代码
# 分类：环境部署
#
# 适用于 macOS（Apple 芯片）、Windows WSL 和 Linux。
# 系统 bash 低于 5 时，从 conda-forge 安装新版 bash。
#
# 用法：
#   bash micromamba.sh               安装和配置
#   bash micromamba.sh --uninstall   卸载，需输入 yes 确认
#   bash micromamba.sh --status      检查是否已安装，退出码 0 表示已安装
#
# 环境变量：
#   BIN_DIR       Micromamba 程序所在目录，默认 ~/.local/bin
#   MAMBA_ROOT    环境和包缓存的根目录，默认 ~/micromamba
#   MM_VERSION    Micromamba 版本，如 2.10.0-0，默认最新版
#   CHANGE_SHELL  登录 shell 不是 bash 时是否改为 bash，默认 yes
#

# 0. 确认用 bash 运行 ----
if [ -z "${BASH_VERSION:-}" ]; then
  echo "# 错误：本脚本要用 bash 运行：bash micromamba.sh" >&2
  exit 1
fi

set -euo pipefail

# 设置 ----
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
MAMBA_ROOT="${MAMBA_ROOT:-$HOME/micromamba}"
MM_VERSION="${MM_VERSION:-}"
CHANGE_SHELL="${CHANGE_SHELL:-yes}"

MM="$BIN_DIR/micromamba"
PROFILE="$HOME/.biobubble.sh"

# 只在终端里用颜色：步骤标题粗体，注意黄色，错误红色。设置 NO_COLOR 时关闭。
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_BOLD=$'\033[1m' C_WARN=$'\033[33m' C_ERR=$'\033[1;31m' C_OFF=$'\033[0m'
else
  C_BOLD="" C_WARN="" C_ERR="" C_OFF=""
fi

msg()  { printf '# %s\n' "$*"; }
step() { printf '#\n%s# %s%s\n' "$C_BOLD" "$*" "$C_OFF"; }
# 开头和结尾的标题，前面空一行“#”。
title() { printf '#\n%s# %s%s\n' "$C_BOLD" "$*" "$C_OFF"; }
warn() { printf '%s# 注意：%s%s\n' "$C_WARN" "$*" "$C_OFF" >&2; }
die()  { printf '%s# 错误：%s%s\n' "$C_ERR" "$*" "$C_OFF" >&2; exit 1; }

# 这两个目录会写进 shell 配置，卸载时还会删除其中的内容，必须是绝对路径。
case "$BIN_DIR" in /*) ;; *) die "BIN_DIR 要写绝对路径，现在是：$BIN_DIR" ;; esac
case "$MAMBA_ROOT" in /*) ;; *) die "MAMBA_ROOT 要写绝对路径，现在是：$MAMBA_ROOT" ;; esac

# 往文件末尾追加一行，已有这一行时不重复追加。
append_once() {
  local line="$1" file="$2"
  touch "$file"
  grep -qxF "$line" "$file" || printf '\n%s\n' "$line" >> "$file"
}

# 检查装没装 ----

# 目录存在不能证明它属于本工具。检查部署时生成的文件。
is_install_dir() {
  [ -d "$MAMBA_ROOT/conda-meta" ] && [ -f "$MAMBA_ROOT/etc/profile.d/mamba.sh" ] &&
    [ ! -x "$MAMBA_ROOT/bin/conda" ]
}

# pwd -P 解析软链接，但在不区分大小写的磁盘上，同一目录仍可能有多种写法。
# 从用户主目录逐级检查到 /。无法确认时也不允许删除。
can_delete_dir() {
  local ancestor
  ancestor="$(cd -P "$HOME" && pwd -P)" || return 1
  while [ -n "$ancestor" ]; do
    [ "$1" -ef "$ancestor" ] && return 1
    ancestor="${ancestor%/*}"
  done
  [ ! "$1" -ef / ]
}

# 先验证两份配置里的标记，避免结束标记缺失时把后续个人设置一起删掉。
check_uninstall() {
  local dir f
  if [ -e "$MAMBA_ROOT" ] || [ -L "$MAMBA_ROOT" ]; then
    dir="$MAMBA_ROOT"
    while [ "$dir" != / ] && [ "${dir%/}" != "$dir" ]; do dir="${dir%/}"; done
    if [ -L "$dir" ] || ! is_install_dir; then
      die "无法确认 $MAMBA_ROOT 是 Micromamba 的安装目录，已停止卸载"
    fi
    can_delete_dir "$dir" || die "不能删除用户目录或它的上级目录：$dir"
  fi

  for f in "$HOME/.bash_profile" "$HOME/.bashrc"; do
    [ -f "$f" ] || continue
    awk '
      /^# >>> mamba initialize >>>$/ { if (inside) exit 1; inside = 1 }
      /^# <<< mamba initialize <<<$/ { if (!inside) exit 1; inside = 0 }
      END { if (inside) exit 1 }
    ' "$f" || die "$f 里的 Micromamba 初始化标记不完整或无法读取，已停止卸载"
  done
}

# 程序、根目录和初始化代码，有一样就算已安装。--status 和卸载都用它判断。
# 初始化代码可能在 ~/.bash_profile（macOS）或 ~/.bashrc（Linux）里，找到的文件记在 INIT_FILES。
installed() {
  local f
  INIT_FILES=""
  for f in "$HOME/.bash_profile" "$HOME/.bashrc"; do
    if grep -q '>>> mamba initialize >>>' "$f" 2>/dev/null; then INIT_FILES="$INIT_FILES $f"; fi
  done
  [ -e "$MM" ] || is_install_dir || [ -n "$INIT_FILES" ]
}

# 卸载 ----

# 前 4 步按 mamba 官方文档的卸载步骤（2026-12-09 读取），再撤销本脚本额外做的改动。
# 不删 ~/.biobubble.sh：它是工具箱的终端设置，biobubble 命令的 PATH 也靠它。
uninstall() {
  local answer envs_txt f tmp
  case "$MAMBA_ROOT" in
    "" | / | "$HOME" | "$HOME/") die "MAMBA_ROOT 不能是 ${MAMBA_ROOT}，已停止卸载" ;;
  esac
  [ -t 0 ] || die "卸载会删除全部环境，只能在终端里运行并确认"

  if ! installed; then
    msg "没有找到 Micromamba，不用卸载"
    exit 0
  fi

  check_uninstall
  title "卸载 Micromamba"
  printf '#\n'
  # 只列出实际存在的东西。
  msg "将删除："
  [ -e "$MM" ] && msg "   程序：$MM"
  if [ -d "$MAMBA_ROOT" ]; then
    msg "   根目录：${MAMBA_ROOT}（$(du -sh "$MAMBA_ROOT" 2>/dev/null | awk '{print $1}')，含全部环境和软件包缓存）"
  fi
  # shellcheck disable=SC2012  # 只是把环境名列给人看，用 ls 就够了。
  if [ -n "$(ls "$MAMBA_ROOT/envs" 2>/dev/null)" ]; then
    msg "   环境：$(ls "$MAMBA_ROOT/envs" | tr '\n' ' ')"
  fi
  [ -n "$INIT_FILES" ] && msg "   初始化代码：${INIT_FILES# }"
  read -r -p "# 确认卸载，输入 yes：" answer || answer=""
  if [ "$answer" != yes ]; then
    msg "已取消，没有删除任何东西"
    exit 0
  fi

  step "1. 去掉 shell 初始化代码"
  if [ -x "$MM" ]; then
    "$MM" shell deinit -s bash -r "$MAMBA_ROOT" > /dev/null
  else
    # 程序已经不在，用不了官方的 deinit，就照它的做法删掉标记之间的代码块。
    for f in "$HOME/.bash_profile" "$HOME/.bashrc"; do
      grep -q '^# >>> mamba initialize >>>$' "$f" 2>/dev/null || continue
      tmp="$(mktemp)"
      sed '/^# >>> mamba initialize >>>$/,/^# <<< mamba initialize <<<$/d' "$f" > "$tmp"
      # 保留原配置文件的权限和软链接。
      cat "$tmp" > "$f"
      rm -f "$tmp"
    done
  fi

  step "2. 删除程序"
  rm -f "$MM"
  # 第 4 步建的 bash 链接指向根目录，根目录删掉后会失效。
  if [ -L "$BIN_DIR/bash" ] && [ "$(readlink "$BIN_DIR/bash")" = "$MAMBA_ROOT/bin/bash" ]; then
    rm -f "$BIN_DIR/bash"
  fi

  step "3. 删除根目录"
  if [ -d "$MAMBA_ROOT" ]; then rm -rf "$MAMBA_ROOT"; fi
  # conda 在这个文件里登记环境位置，去掉已删除环境的记录。
  envs_txt="$HOME/.conda/environments.txt"
  if [ -f "$envs_txt" ]; then
    awk -v r="$MAMBA_ROOT" '$0 != r && index($0, r "/") != 1' "$envs_txt" > "$envs_txt.tmp"
    mv "$envs_txt.tmp" "$envs_txt"
  fi

  # 官方文档把删除配置文件列为可选，并提醒 conda 也读这两个文件。
  step "4. 配置文件"
  read -r -p "# 也删除 ~/.condarc 和 ~/.mambarc 吗？还要用 conda 时选 N [y/N] " answer || answer=""
  case "$answer" in
    y | Y) rm -f "$HOME/.condarc" "$HOME/.mambarc"; msg "   已删除" ;;
    *)     msg "   保留" ;;
  esac

  title "Micromamba 卸载完成"
  msg "重启终端，设置才会生效"
  printf '#\n'
}

# 不认识的参数要报错：写错的 --uninstall 不能被当成安装。
[ "$#" -le 1 ] || die "参数过多：$*"
[ "$#" -eq 0 ] || [ -n "$1" ] || die "参数不能为空"
case "${1:-}" in
  "") ;;
  --uninstall) uninstall; exit 0 ;;
  --status) if installed; then msg "已安装"; exit 0; else msg "未安装"; exit 1; fi ;;
  *) die "不认识的参数：$1。用法：bash micromamba.sh [--uninstall | --status]" ;;
esac

# 1. 检查平台 ----
title "部署 Micromamba 工作环境"
step "1. 检查平台"

case "$(uname -s)" in
  Darwin) OS=osx ;;
  Linux)  OS=linux ;;
  *)      die "不支持的系统：$(uname -s)" ;;
esac

case "$(uname -m)" in
  arm64 | aarch64) ARCH=arm64 ;;
  x86_64)          ARCH=64 ;;
  *)               die "不支持的 CPU 架构：$(uname -m)" ;;
esac

# M 芯片的 Mac 上，终端在 Rosetta 下运行时 uname -m 会显示 x86_64。
if [ "$OS" = osx ] && [ "$(sysctl -in sysctl.proc_translated 2>/dev/null)" = 1 ]; then
  warn "终端正在 Rosetta 下运行，改为安装 arm64 版本"
  ARCH=arm64
fi

# Micromamba 的 Linux ARM 版本叫 linux-aarch64，不叫 linux-arm64。
[ "$OS" = linux ] && [ "$ARCH" = arm64 ] && ARCH=aarch64
PLATFORM="$OS-$ARCH"

IS_WSL=no
grep -qi microsoft /proc/version 2>/dev/null && IS_WSL=yes

command -v curl >/dev/null || die "找不到 curl，先安装 curl 再运行"

# 先查系统 bash 的版本，让运行一开始就看到全部情况。
# 新版 bash 来自 conda-forge，要等第 2 步装好 Micromamba，所以安装放在第 4 步。
SYS_BASH="$(command -v bash)"
# shellcheck disable=SC2016  # 变量要留给被调用的 bash 展开，所以用单引号。
SYS_BASH_VER="$("$SYS_BASH" -c 'echo $BASH_VERSION')"
NEW_BASH="$MAMBA_ROOT/bin/bash"
NEED_BASH=no
[ "${SYS_BASH_VER%%.*}" -ge 5 ] || NEED_BASH=yes

[ "$IS_WSL" = yes ] && PLATFORM_NOTE="（WSL）" || PLATFORM_NOTE=""
msg "   平台：$PLATFORM$PLATFORM_NOTE"
if [ "$NEED_BASH" = no ]; then
  msg "   bash：${SYS_BASH_VER%%(*}"
elif [ -x "$NEW_BASH" ]; then
  msg "   bash：${SYS_BASH_VER%%(*}，base 环境里已有新版"
else
  msg "   bash：${SYS_BASH_VER%%(*}，低于 5，第 4 步安装新版"
fi

# WSL 里访问 /mnt/c 这类 Windows 磁盘慢，还会遇到权限问题，
# 所以环境根目录必须放在 Linux 自己的目录里。
# 只在 WSL 里检查：Linux 上常把数据盘挂在 /mnt 下，放在那里没有问题。
if [ "$IS_WSL" = yes ]; then
  case "$MAMBA_ROOT" in
    /mnt/[a-z] | /mnt/[a-z]/*) die "MAMBA_ROOT 在 Windows 磁盘上（${MAMBA_ROOT}），改到 Linux 目录，例如 ~/micromamba" ;;
  esac
fi

# 2. 安装 Micromamba ----
step "2. 安装 Micromamba"

if [ -x "$MM" ]; then
  msg "   已安装 $("$MM" --version)，跳过。要升级，运行 micromamba self-update"
  [ -z "$MM_VERSION" ] || warn "已安装，MM_VERSION 没有生效。要换版本，运行 micromamba self-update --version $MM_VERSION"
else
  if [ -n "$MM_VERSION" ]; then
    BASE_URL="https://github.com/mamba-org/micromamba-releases/releases/download/$MM_VERSION"
  else
    BASE_URL="https://github.com/mamba-org/micromamba-releases/releases/latest/download"
  fi

  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_DIR"' EXIT

  # 网络不稳时，curl 自动重试 3 次。
  curl -fsSL --retry 3 "$BASE_URL/micromamba-$PLATFORM"        -o "$TMP_DIR/micromamba" \
    || die "下载 Micromamba 失败，检查网络能否访问 github.com"
  curl -fsSL --retry 3 "$BASE_URL/micromamba-$PLATFORM.sha256" -o "$TMP_DIR/micromamba.sha256" \
    || die "下载校验文件失败，检查网络能否访问 github.com"

  # 校验 SHA-256，防止下载的文件不完整或被篡改。
  expected="$(tr -d '[:space:]' < "$TMP_DIR/micromamba.sha256")"
  if command -v sha256sum >/dev/null; then
    actual="$(sha256sum "$TMP_DIR/micromamba" | cut -d' ' -f1)"
  else
    actual="$(shasum -a 256 "$TMP_DIR/micromamba" | cut -d' ' -f1)"
  fi
  [ "$expected" = "$actual" ] || die "SHA-256 校验失败，已停止安装"

  mkdir -p "$BIN_DIR"
  mv "$TMP_DIR/micromamba" "$MM"
  chmod +x "$MM"
  msg "   已安装 $("$MM" --version)：$MM"
fi

# 3. 配置 channel ----
step "3. 配置 channel"
msg "   conda-forge、bioconda，严格优先级"

# 按 bioconda 官方推荐的顺序写入 ~/.condarc。
"$MM" config prepend channels bioconda
"$MM" config prepend channels conda-forge
"$MM" config set channel_priority strict

# 原有的 defaults channel 不删，只提醒。
# 不用管道：grep -q 提前退出时 Micromamba 会收到 SIGPIPE，在 pipefail 下判断会出错。
if grep -qw defaults <<< "$("$MM" config get channels 2>/dev/null)"; then
  warn "配置文件 ~/.condarc 里还有 defaults channel，bioconda 官方已不推荐。要删除，运行 micromamba config remove channels defaults"
fi

# 4. 安装新版 bash ----
step "4. 安装新版 bash"

# macOS 自带的 bash 停在 3.2，不支持关联数组、mapfile 等常用写法。
# 新版 bash 装进 base 环境，再在 ~/.local/bin 里建链接，让 PATH 先找到它。
# 登录 shell 不指向它，以后删掉或重装 Micromamba，终端照样能打开。
if [ "$NEED_BASH" = yes ] && [ ! -x "$NEW_BASH" ]; then
  "$MM" install -y -q -r "$MAMBA_ROOT" -n base bash
fi

if [ -x "$NEW_BASH" ]; then
  ln -sf "$NEW_BASH" "$BIN_DIR/bash"
  # shellcheck disable=SC2016  # 同上，变量留给新版 bash 展开。
  msg "   已安装 bash $("$NEW_BASH" -c 'echo ${BASH_VERSION%%(*}')"
else
  msg "   不需要，跳过"
fi

# 5. 配置 bash ----
step "5. 配置 bash"

## 5.1 登录 shell 改成 bash ----
if [ "$OS" = osx ]; then
  login_shell="$(dscl . -read "/Users/$(id -un)" UserShell 2>/dev/null | awk '{print $2}' || true)"
else
  login_shell="$(getent passwd "$(id -un)" | cut -d: -f7 || true)"
fi
# 网络账号等情况下查不到，改用当前会话的 SHELL。
[ -n "$login_shell" ] || login_shell="${SHELL:-未知}"

if [ "$(basename "$login_shell")" = bash ]; then
  msg "   登录 shell 已是 bash"
elif [ "$CHANGE_SHELL" = yes ]; then
  # 用系统自带的 /bin/bash：chsh 只接受 /etc/shells 里列出的 shell，
  # 而 PATH 里先找到的可能是 conda 装的 bash。
  new_shell=/bin/bash
  [ -x "$new_shell" ] || new_shell="$(command -v bash)"
  msg "   登录 shell 是 ${login_shell}，改为 ${new_shell}（需要输入登录密码）"
  chsh -s "$new_shell" || warn "没能修改登录 shell。之后可以手动运行 chsh -s $new_shell"
else
  warn "登录 shell 是 ${login_shell}，CHANGE_SHELL=no，没有修改"
fi

## 5.2 写入 Micromamba 的初始化代码 ----

# macOS 上写进 ~/.bash_profile（2.10.0 实测），Linux 上按官方文档写进 ~/.bashrc。
"$MM" shell init --shell bash --root-prefix "$MAMBA_ROOT" -q > /dev/null

## 5.3 生成 ~/.biobubble.sh ----

# 写法参照 Biostar Handbook 的 biostar.sh。
# 每次运行都重写这个文件，个人设置写在 ~/.biobubble.local.sh 里。
cat > "$PROFILE" <<EOF
#
# biobubble 的 bash 设置，由部署脚本（micromamba.sh 或 miniconda.sh）生成，重新运行脚本会覆盖本文件。
#

# 把 biobubble 命令、新版 bash 和 Micromamba 所在的目录放到 PATH 最前面。
# 已经在 PATH 里但排在后面时，先拿掉再放到最前，这样先找到新版 bash。
_bb_dir="$BIN_DIR"
_bb_path=":\$PATH:"
_bb_path="\${_bb_path//":\$_bb_dir:"/:}"
_bb_path="\${_bb_path#:}"
export PATH="\$_bb_dir:\${_bb_path%:}"
unset _bb_dir _bb_path
EOF

cat >> "$PROFILE" <<'EOF'

# 只在交互式终端里生效的设置，不影响脚本。
case $- in
  *i*) ;;
  *) return ;;
esac

# ll 列出详细信息，包括隐藏文件，文件大小用 K、M、G 表示。macOS 和 Linux 的颜色参数不同。
if [ "$(uname)" = Darwin ]; then
  alias ll='ls -lahFG'
else
  alias ll='ls -lahF --color=auto'
fi

# 删除、移动、复制会覆盖文件时，先询问。
alias rm='rm -i'
alias mv='mv -i'
alias cp='cp -i'

# 提示符：第一行是“用户@主机 当前目录”，第二行输入命令。
# 同时登录几台机器时，看主机名就知道在哪台上。
# 不用 export：PS1 里是 bash 的写法，传给 sh 等其他 shell 会显示成乱码。
PS1='\[\e]0;\w\a\]\n\[\e[32m\]\u@\h \[\e[33m\]\w\[\e[0m\]\n\$ '

# sort、join、comm 按字节排序，结果在各台机器上一致；中文显示不受影响。
export LC_COLLATE=C

# 关闭 macOS 提示改用 zsh 的信息。
export BASH_SILENCE_DEPRECATION_WARNING=1

# 自己的设置写在 ~/.biobubble.local.sh 里，重新运行部署脚本时不会被覆盖。
if [ -f ~/.biobubble.local.sh ]; then
  source ~/.biobubble.local.sh
fi
EOF

append_once 'source ~/.biobubble.sh' "$HOME/.bashrc"

## 5.4 让登录 shell 也读取 ~/.bashrc ----

# macOS 的终端每次打开都是登录 shell，只读 ~/.bash_profile。
# Linux 上没有 ~/.bash_profile 时，bash 读 ~/.profile，
# 所以不能新建 ~/.bash_profile 把它挡住。
if [ "$OS" = osx ] || [ -f "$HOME/.bash_profile" ]; then
  if ! grep -q '\.bashrc' "$HOME/.bash_profile" 2>/dev/null; then
    append_once '[ -f ~/.bashrc ] && source ~/.bashrc' "$HOME/.bash_profile"
  fi
fi

# 6. 完成 ----
title "Micromamba $("$MM" --version) 部署完成"
msg "环境根目录：$MAMBA_ROOT"
msg "重启终端，设置才会生效"
printf '#\n'
