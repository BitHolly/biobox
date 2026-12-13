#!/usr/bin/env bash
#
# 说明：部署 Miniconda 工作环境（不创建分析环境）
# 卸载：删除 Miniconda 安装目录、全部环境和 bash 里的初始化代码
# 分类：环境部署
#
# 适用于 macOS（Apple 芯片）、Windows WSL 和 Linux。
# 按 Anaconda 官方的静默方式安装，运行即视为同意 Miniconda 最终用户许可协议。
# 系统 bash 低于 5 时，从 conda-forge 安装新版 bash。
#
# 用法：
#   bash miniconda.sh               安装和配置
#   bash miniconda.sh --uninstall   卸载，需输入 yes 确认
#   bash miniconda.sh --status      检查是否已安装，退出码 0 表示已安装
#
# 环境变量：
#   BIN_DIR       新版 bash 链接所在目录，默认 ~/.local/bin
#   MC_ROOT       安装目录，默认 ~/miniconda3，路径不能含空格
#   MC_VERSION    安装包版本，如 py313_26.9.4-1，默认最新版
#   CHANGE_SHELL  登录 shell 不是 bash 时是否改为 bash，默认 yes
#

# 0. 确认用 bash 运行 ----
if [ -z "${BASH_VERSION:-}" ]; then
  echo "# 错误：本脚本要用 bash 运行：bash miniconda.sh" >&2
  exit 1
fi

set -euo pipefail

# 设置 ----
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
MC_ROOT="${MC_ROOT:-$HOME/miniconda3}"
MC_VERSION="${MC_VERSION:-}"
CHANGE_SHELL="${CHANGE_SHELL:-yes}"

CONDA="$MC_ROOT/bin/conda"
PROFILE="$HOME/.biobubble.sh"
REPO_URL="https://repo.anaconda.com/miniconda"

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
case "$MC_ROOT" in /*) ;; *) die "MC_ROOT 要写绝对路径，现在是：$MC_ROOT" ;; esac

# 往文件末尾追加一行，已有这一行时不重复追加。
append_once() {
  local line="$1" file="$2"
  touch "$file"
  grep -qxF "$line" "$file" || printf '\n%s\n' "$line" >> "$file"
}

# 检查装没装 ----

# 目录存在不能证明它属于本工具。检查部署时生成的文件。
is_install_dir() {
  [ -f "$MC_ROOT/conda-meta/history" ] &&
    { [ -x "$CONDA" ] || [ -f "$MC_ROOT/etc/profile.d/conda.sh" ]; }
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
  if [ -e "$MC_ROOT" ] || [ -L "$MC_ROOT" ]; then
    dir="$MC_ROOT"
    while [ "$dir" != / ] && [ "${dir%/}" != "$dir" ]; do dir="${dir%/}"; done
    if [ -L "$dir" ] || ! is_install_dir; then
      die "无法确认 $MC_ROOT 是 Miniconda 的安装目录，已停止卸载"
    fi
    can_delete_dir "$dir" || die "不能删除用户目录或它的上级目录：$dir"
  fi

  for f in "$HOME/.bash_profile" "$HOME/.bashrc"; do
    [ -f "$f" ] || continue
    awk '
      /^# >>> conda initialize >>>$/ { if (inside) exit 1; inside = 1 }
      /^# <<< conda initialize <<<$/ { if (!inside) exit 1; inside = 0 }
      END { if (inside) exit 1 }
    ' "$f" || die "$f 里的 Miniconda 初始化标记不完整或无法读取，已停止卸载"
  done
}

# 安装目录和初始化代码，有一样就算已安装。--status 和卸载都用它判断。
# 初始化代码可能在 ~/.bash_profile（macOS）或 ~/.bashrc（Linux）里，找到的文件记在 INIT_FILES。
installed() {
  local f
  INIT_FILES=""
  for f in "$HOME/.bash_profile" "$HOME/.bashrc"; do
    if grep -q '>>> conda initialize >>>' "$f" 2>/dev/null; then INIT_FILES="$INIT_FILES $f"; fi
  done
  is_install_dir || [ -n "$INIT_FILES" ]
}

# 卸载 ----

# 按 Anaconda 官方文档的卸载步骤（2026-12-10 读取）：
# 24.11.1 及以后的版本运行安装目录里的 uninstall.sh，更早的版本手动卸载。
# 不删 ~/.conda：Micromamba 也在里面的 environments.txt 登记环境。
# 不删 ~/.biobubble.sh：它是工具箱的终端设置，biobubble 命令的 PATH 也靠它。
uninstall() {
  local answer envs_txt f tmp rm_config=no log opts=(-y)
  case "$MC_ROOT" in
    "" | / | "$HOME" | "$HOME/") die "MC_ROOT 不能是 ${MC_ROOT}，已停止卸载" ;;
  esac
  [ -t 0 ] || die "卸载会删除全部环境，只能在终端里运行并确认"

  if ! installed; then
    msg "没有找到 Miniconda，不用卸载"
    exit 0
  fi

  check_uninstall
  title "卸载 Miniconda"
  printf '#\n'
  # 只列出实际存在的东西。
  msg "将删除："
  if [ -d "$MC_ROOT" ]; then
    msg "   安装目录：${MC_ROOT}（$(du -sh "$MC_ROOT" 2>/dev/null | awk '{print $1}')，含全部环境和软件包缓存）"
  fi
  # shellcheck disable=SC2012  # 只是把环境名列给人看，用 ls 就够了。
  if [ -n "$(ls "$MC_ROOT/envs" 2>/dev/null)" ]; then
    msg "   环境：$(ls "$MC_ROOT/envs" | tr '\n' ' ')"
  fi
  [ -n "$INIT_FILES" ] && msg "   初始化代码：${INIT_FILES# }"
  read -r -p "# 确认卸载，输入 yes：" answer || answer=""
  if [ "$answer" != yes ]; then
    msg "已取消，没有删除任何东西"
    exit 0
  fi

  # 官方文档把删除配置文件列为可选；Micromamba 也读 ~/.condarc。
  read -r -p "# 也删除 ~/.condarc 等用户配置文件吗？还要用 Micromamba 或其他 conda 时选 N [y/N] " answer || answer=""
  case "$answer" in y | Y) rm_config=yes ;; esac

  # 官方要求先退出 base 环境。脚本里改不了用户终端的状态，
  # 只去掉继承来的 conda 环境变量，免得卸载脚本以为环境还在用。
  for f in $(compgen -v | grep '^CONDA_' || true); do unset "$f"; done

  if [ -x "$MC_ROOT/uninstall.sh" ]; then
    step "1. 运行官方卸载脚本"
    # 卸载脚本会逐个列出删除的包，输出存进日志，出错时再显示。
    # 日志不能放在安装目录里，它会被删掉。
    log="$(mktemp)"
    [ "$rm_config" = yes ] && opts+=(--remove-config-files user)
    "$MC_ROOT/uninstall.sh" "${opts[@]}" > "$log" 2>&1 \
      || { cat "$log" >&2; rm -f "$log"; die "官方卸载脚本出错，输出见上方。关掉所有终端窗口再试一次"; }
    rm -f "$log"
    msg "   已删除安装目录、全部环境和初始化代码"
    [ "$rm_config" = yes ] && msg "   已删除用户配置文件"
  else
    # 24.11.1 之前的安装包没有 uninstall.sh，按官方的手动卸载步骤做。
    step "1. 手动卸载"
    if [ -x "$CONDA" ]; then
      "$CONDA" init --reverse --all > /dev/null
    else
      # conda 已经不在，用不了 init --reverse，就照它的做法删掉标记之间的代码块。
      for f in "$HOME/.bash_profile" "$HOME/.bashrc"; do
        grep -q '^# >>> conda initialize >>>$' "$f" 2>/dev/null || continue
        tmp="$(mktemp)"
        sed '/^# >>> conda initialize >>>$/,/^# <<< conda initialize <<<$/d' "$f" > "$tmp"
        # 保留原配置文件的权限和软链接。
        cat "$tmp" > "$f"
        rm -f "$tmp"
      done
    fi
    if [ -d "$MC_ROOT" ]; then rm -rf "$MC_ROOT"; fi
    # conda 在这个文件里登记环境位置，去掉已删除环境的记录。
    envs_txt="$HOME/.conda/environments.txt"
    if [ -f "$envs_txt" ]; then
      awk -v r="$MC_ROOT" '$0 != r && index($0, r "/") != 1' "$envs_txt" > "$envs_txt.tmp"
      mv "$envs_txt.tmp" "$envs_txt"
    fi
    [ "$rm_config" = yes ] && rm -f "$HOME/.condarc"
  fi

  step "2. 删除新版 bash 的链接"
  # 第 4 步建的链接指向安装目录里的 bash 环境，安装目录删掉后会失效。
  if [ -L "$BIN_DIR/bash" ] && [ "$(readlink "$BIN_DIR/bash")" = "$MC_ROOT/envs/bash/bin/bash" ]; then
    rm -f "$BIN_DIR/bash"
    msg "   已删除 $BIN_DIR/bash"
  else
    msg "   没有，跳过"
  fi

  title "Miniconda 卸载完成"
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
  *) die "不认识的参数：$1。用法：bash miniconda.sh [--uninstall | --status]" ;;
esac

# 1. 检查平台 ----
title "部署 Miniconda 工作环境"
step "1. 检查平台"

case "$(uname -s)" in
  Darwin) OS=MacOSX ;;
  Linux)  OS=Linux ;;
  *)      die "不支持的系统：$(uname -s)" ;;
esac

case "$(uname -m)" in
  arm64 | aarch64) ARCH=arm64 ;;
  x86_64)          ARCH=x86_64 ;;
  *)               die "不支持的 CPU 架构：$(uname -m)" ;;
esac

# M 芯片的 Mac 上，终端在 Rosetta 下运行时 uname -m 会显示 x86_64。
if [ "$OS" = MacOSX ] && [ "$(sysctl -in sysctl.proc_translated 2>/dev/null)" = 1 ]; then
  warn "终端正在 Rosetta 下运行，改为安装 arm64 版本"
  ARCH=arm64
fi

# Miniconda 的 Linux ARM 安装包叫 Linux-aarch64，不叫 Linux-arm64。
[ "$OS" = Linux ] && [ "$ARCH" = arm64 ] && ARCH=aarch64
PLATFORM="$OS-$ARCH"

IS_WSL=no
grep -qi microsoft /proc/version 2>/dev/null && IS_WSL=yes

command -v curl >/dev/null || die "找不到 curl，先安装 curl 再运行"

# 先查系统 bash 的版本，让运行一开始就看到全部情况。
# 新版 bash 来自 conda-forge，要等第 2 步装好 Miniconda，所以安装放在第 4 步。
SYS_BASH="$(command -v bash)"
# shellcheck disable=SC2016  # 变量要留给被调用的 bash 展开，所以用单引号。
SYS_BASH_VER="$("$SYS_BASH" -c 'echo $BASH_VERSION')"
NEW_BASH="$MC_ROOT/envs/bash/bin/bash"
NEED_BASH=no
[ "${SYS_BASH_VER%%.*}" -ge 5 ] || NEED_BASH=yes

[ "$IS_WSL" = yes ] && PLATFORM_NOTE="（WSL）" || PLATFORM_NOTE=""
msg "   平台：$PLATFORM$PLATFORM_NOTE"
if [ "$NEED_BASH" = no ]; then
  msg "   bash：${SYS_BASH_VER%%(*}"
elif [ -x "$NEW_BASH" ]; then
  msg "   bash：${SYS_BASH_VER%%(*}，bash 环境里已有新版"
else
  msg "   bash：${SYS_BASH_VER%%(*}，低于 5，第 4 步安装新版"
fi

# Anaconda 从 2025-08-15 起不再构建 Intel Mac 的包，Intel 版安装包停在 25.7.x。
# conda-forge 和 bioconda 仍有 osx-64 的包，所以照常安装。
[ "$PLATFORM" = MacOSX-x86_64 ] && warn "Intel Mac 的 Miniconda 安装包停在 25.7.x，不会再有新版"

# 官方安装包要求安装路径里没有空格。
case "$MC_ROOT" in
  *" "*) die "MC_ROOT 里有空格（${MC_ROOT}），换一个没有空格的目录" ;;
esac

# WSL 里访问 /mnt/c 这类 Windows 磁盘慢，还会遇到权限问题，
# 所以安装目录必须放在 Linux 自己的目录里。
# 只在 WSL 里检查：Linux 上常把数据盘挂在 /mnt 下，放在那里没有问题。
if [ "$IS_WSL" = yes ]; then
  case "$MC_ROOT" in
    /mnt/[a-z] | /mnt/[a-z]/*) die "MC_ROOT 在 Windows 磁盘上（${MC_ROOT}），改到 Linux 目录，例如 ~/miniconda3" ;;
  esac
fi

# 2. 安装 Miniconda ----
step "2. 安装 Miniconda"

if [ -x "$CONDA" ]; then
  msg "   已安装 $("$CONDA" --version)，跳过。要升级，运行 conda update -n base conda"
  [ -z "$MC_VERSION" ] || warn "已安装，MC_VERSION 没有生效。要换版本，先卸载再重新运行"
elif [ -e "$MC_ROOT" ]; then
  # 官方安装包遇到已存在的目录会报错退出，这里提前说明原因。
  die "$MC_ROOT 已存在，但里面没有 conda。确认不再需要后删除它，或用 MC_ROOT 换一个目录"
else
  INSTALLER="Miniconda3-${MC_VERSION:-latest}-$PLATFORM.sh"

  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_DIR"' EXIT

  # 安装包有 100～200 MB，显示下载进度；网络不稳时，curl 自动重试 3 次。
  curl -fL --progress-bar --retry 3 "$REPO_URL/$INSTALLER" -o "$TMP_DIR/$INSTALLER" \
    || die "下载 $INSTALLER 失败，检查网络能否访问 repo.anaconda.com，或 MC_VERSION 是否写对"

  # 校验 SHA-256，防止下载的文件不完整或被篡改。
  # 官方的 SHA-256 列在下载目录的网页表格里，取安装包那一行之后的第一个 64 位十六进制串。
  # 不用 head：head 提前退出时 grep 会收到 SIGPIPE，在 pipefail 下整条命令算失败。
  index_html="$(curl -fsSL --retry 3 "$REPO_URL/")" \
    || die "下载校验信息失败，检查网络能否访问 repo.anaconda.com"
  expected="$(grep -F -A4 ">$INSTALLER<" <<< "$index_html" | grep -oE '[0-9a-f]{64}' | sed -n 1p || true)"
  [ -n "$expected" ] || die "在 $REPO_URL/ 上没有找到 $INSTALLER 的 SHA-256，已停止安装"
  if command -v sha256sum >/dev/null; then
    actual="$(sha256sum "$TMP_DIR/$INSTALLER" | cut -d' ' -f1)"
  else
    actual="$(shasum -a 256 "$TMP_DIR/$INSTALLER" | cut -d' ' -f1)"
  fi
  [ "$expected" = "$actual" ] || die "SHA-256 校验失败，已停止安装"

  # -b 静默安装，不修改 shell 配置；-p 指定安装目录。shell 初始化放在第 5 步。
  msg "   安装到 ${MC_ROOT}，需要几分钟"
  bash "$TMP_DIR/$INSTALLER" -b -p "$MC_ROOT" > "$TMP_DIR/install.log" 2>&1 \
    || { cat "$TMP_DIR/install.log" >&2; die "miniconda 安装失败，输出见上方"; }
  msg "   已安装 $("$CONDA" --version)：$MC_ROOT"
fi

# 3. 配置 channel ----
step "3. 配置 channel"
msg "   conda-forge、bioconda，严格优先级"

# ~/.condarc 原来不存在时，conda config 新建它时会自动加上 defaults（26.9.4 实测）。
had_condarc=no
[ -f "$HOME/.condarc" ] && had_condarc=yes

# 运行 conda config。channel 已存在时 conda 会输出一条提示，平时不显示；
# 出错时（如 ~/.condarc 格式有误）才把输出显示出来，免得脚本不声不响地停下。
conda_config() {
  local out
  out="$("$CONDA" config "$@" 2>&1)" \
    || { printf '%s\n' "$out" >&2; die "conda config $* 出错，输出见上方"; }
}

# 按 bioconda 官方推荐的顺序写入 ~/.condarc。
conda_config --prepend channels bioconda
conda_config --prepend channels conda-forge
conda_config --set channel_priority strict

# defaults 来自两处：安装目录里的 .condarc（安装包自带），以及上面自动加进 ~/.condarc 的。
# 这两处都是安装带来的，直接去掉；用户原有的 defaults 不删，只提醒。
"$CONDA" config --system --remove channels defaults 2>/dev/null || true
[ "$had_condarc" = yes ] || "$CONDA" config --remove channels defaults 2>/dev/null || true

# 不用管道：grep -q 提前退出时 conda 会收到 SIGPIPE，在 pipefail 下判断会出错。
if grep -qw defaults <<< "$("$CONDA" config --show channels 2>/dev/null)"; then
  warn "配置文件 ~/.condarc 里还有 defaults channel，用它要先接受 Anaconda 的服务条款，bioconda 官方也已不推荐。要删除，运行 conda config --remove channels defaults"
fi

# 4. 安装新版 bash ----
step "4. 安装新版 bash"

# macOS 自带的 bash 停在 3.2，不支持关联数组、mapfile 等常用写法。
# 新版 bash 装进单独的 bash 环境，不装进 base：base 里的 conda 来自 defaults，
# 往 base 装 conda-forge 的包会把 conda、openssl 等一起换成 conda-forge 的版本（26.9.4 实测）。
# 再在 ~/.local/bin 里建链接，让 PATH 先找到它。
# 登录 shell 不指向它，以后删掉或重装 Miniconda，终端照样能打开。
if [ "$NEED_BASH" = yes ] && [ ! -x "$NEW_BASH" ]; then
  # 已有同名目录时，create -y 会覆盖原环境。只在刚创建的空目录里安装。
  bash_env="$MC_ROOT/envs/bash"
  mkdir -p "$MC_ROOT/envs"
  mkdir "$bash_env" || die "不能新建 $bash_env，已停止安装 Bash，原目录保留"
  if ! "$CONDA" create -y -q -p "$bash_env" bash > /dev/null; then
    rmdir "$bash_env" 2>/dev/null || true
    die "没能在 $bash_env 安装 Bash"
  fi
fi

if [ -x "$NEW_BASH" ]; then
  mkdir -p "$BIN_DIR"
  ln -sf "$NEW_BASH" "$BIN_DIR/bash"
  # shellcheck disable=SC2016  # 同上，变量留给新版 bash 展开。
  msg "   已安装 bash $("$NEW_BASH" -c 'echo ${BASH_VERSION%%(*}')"
else
  msg "   不需要，跳过"
fi

# 5. 配置 bash ----
step "5. 配置 bash"

## 5.1 登录 shell 改成 bash ----
if [ "$OS" = MacOSX ]; then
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

## 5.2 写入 conda 的初始化代码 ----

# 官方静默安装后运行 conda init --all；工具箱只用 bash，所以只初始化 bash。
# macOS 上写进 ~/.bash_profile，Linux 上写进 ~/.bashrc（26.9.4 实测 macOS）。
"$CONDA" init bash > /dev/null

# 打开终端时不自动进入 base，和 Micromamba 一致，免得把分析软件装进 base。
# 写进安装目录里的 .condarc：mirror.sh 会重写 ~/.condarc，写在那里会丢。
# 25.5 起这个设置叫 auto_activate，更早的版本叫 auto_activate_base。
"$CONDA" config --system --set auto_activate false 2>/dev/null \
  || "$CONDA" config --system --set auto_activate_base false

## 5.3 生成 ~/.biobubble.sh ----

# 写法参照 Biostar Handbook 的 biostar.sh，和 micromamba.sh 生成的内容相同。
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
if [ "$OS" = MacOSX ] || [ -f "$HOME/.bash_profile" ]; then
  if ! grep -q '\.bashrc' "$HOME/.bash_profile" 2>/dev/null; then
    append_once '[ -f ~/.bashrc ] && source ~/.bashrc' "$HOME/.bash_profile"
  fi
fi

# 6. 完成 ----
title "Miniconda 部署完成（$("$CONDA" --version)）"
msg "安装目录：$MC_ROOT"
msg "重启终端，设置才会生效"
printf '#\n'
