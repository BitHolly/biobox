#!/usr/bin/env bash
#
# 说明：部署 micromamba 工作环境（不创建分析环境）
#
# micromamba.sh：为 biobubble 部署 micromamba 工作环境。
#
# 适用于 macOS（M 芯片）、Windows WSL 和 Linux 服务器。
# 只安装和配置 micromamba，不创建分析环境；各组学的环境另行部署。
# 系统 bash 低于 5（如 macOS 自带的 3.2）时，另从 conda-forge 装新版 bash。
#
# 用法：
#   bash micromamba.sh
#
# 可用环境变量覆盖的设置：
#   BIN_DIR       micromamba 程序存放的目录，默认 ~/.local/bin
#   MAMBA_ROOT    环境和包缓存的根目录，默认 ~/micromamba
#   MM_VERSION    指定 micromamba 版本（如 2.10.0-0），默认最新版
#   CHANGE_SHELL  登录 shell 不是 bash 时是否改成 bash，默认 yes
#

# ---- 0. 必须用 bash 运行 -------------------------------------------------
if [ -z "${BASH_VERSION:-}" ]; then
  echo "# 错误：请用 bash 运行本脚本：bash micromamba.sh" >&2
  exit 1
fi

set -euo pipefail

# ---- 设置 ----------------------------------------------------------------
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
MAMBA_ROOT="${MAMBA_ROOT:-$HOME/micromamba}"
MM_VERSION="${MM_VERSION:-}"
CHANGE_SHELL="${CHANGE_SHELL:-yes}"

MM="$BIN_DIR/micromamba"
PROFILE="$HOME/.biobubble.sh"

msg()  { printf '# %s\n' "$*"; }
warn() { printf '# 注意：%s\n' "$*" >&2; }
die()  { printf '# 错误：%s\n' "$*" >&2; exit 1; }

# 往文件末尾追加一行，已有这一行时不重复追加。
append_once() {
  local line="$1" file="$2"
  touch "$file"
  grep -qxF "$line" "$file" || printf '\n%s\n' "$line" >> "$file"
}

# ---- 1. 检查平台 ---------------------------------------------------------
msg "1. 检查平台"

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

# micromamba 的 Linux ARM 版本名为 linux-aarch64。
[ "$OS" = linux ] && [ "$ARCH" = arm64 ] && ARCH=aarch64
PLATFORM="$OS-$ARCH"

IS_WSL=no
grep -qi microsoft /proc/version 2>/dev/null && IS_WSL=yes

command -v curl >/dev/null || die "找不到 curl，请先安装 curl"

msg "   平台：$PLATFORM  WSL：$IS_WSL"

# WSL 里访问 /mnt/c 这类 Windows 磁盘很慢，还会遇到权限问题，环境要放在 Linux 自己的目录里。
case "$MAMBA_ROOT" in
  /mnt/*) die "MAMBA_ROOT 在 Windows 磁盘上（$MAMBA_ROOT），请改到 Linux 目录，例如 ~/micromamba" ;;
esac

# ---- 2. 安装 micromamba --------------------------------------------------
msg "2. 安装 micromamba"

if [ -x "$MM" ]; then
  msg "   已安装（$("$MM" --version)），跳过下载。升级请运行：micromamba self-update"
else
  if [ -n "$MM_VERSION" ]; then
    BASE_URL="https://github.com/mamba-org/micromamba-releases/releases/download/$MM_VERSION"
  else
    BASE_URL="https://github.com/mamba-org/micromamba-releases/releases/latest/download"
  fi

  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_DIR"' EXIT

  # 网络不稳时自动重试 3 次。
  curl -fsSL --retry 3 "$BASE_URL/micromamba-$PLATFORM"        -o "$TMP_DIR/micromamba" \
    || die "下载 micromamba 失败，请检查网络能否访问 github.com"
  curl -fsSL --retry 3 "$BASE_URL/micromamba-$PLATFORM.sha256" -o "$TMP_DIR/micromamba.sha256" \
    || die "下载校验文件失败，请检查网络能否访问 github.com"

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
  msg "   已安装 $("$MM" --version) 到 $MM"
fi

# ---- 3. 配置 channel -----------------------------------------------------
msg "3. 配置 channel（conda-forge 优先，其次 bioconda，严格优先级）"

# 按 bioconda 官方推荐的顺序，写入 ~/.condarc。
"$MM" config prepend channels bioconda
"$MM" config prepend channels conda-forge
"$MM" config set channel_priority strict

# ~/.condarc 里原有的 defaults channel 不会被删掉，只提醒。
if "$MM" config get channels 2>/dev/null | grep -qw defaults; then
  warn "~/.condarc 里还有 defaults channel，bioconda 官方已不推荐使用，可运行：micromamba config remove channels defaults"
fi

# ---- 4. 安装新版 bash ----------------------------------------------------
msg "4. 检查 bash 版本"

# macOS 自带的 bash 停在 3.2，不支持关联数组、mapfile 等常用写法。
# 系统里的 bash 低于 5 时，从 conda-forge 把 bash 装进 base 环境，
# 再在 ~/.local/bin 里放一个链接，让 PATH 里先找到新版 bash。
# 登录 shell 不指向它：以后删掉或重装 micromamba，终端也照样能打开。
NEW_BASH="$MAMBA_ROOT/bin/bash"

if [ -x "$NEW_BASH" ]; then
  msg "   base 环境里已有 bash $("$NEW_BASH" -c 'echo $BASH_VERSION')"
else
  sys_bash="$(command -v bash)"
  sys_major="$("$sys_bash" -c 'echo ${BASH_VERSINFO[0]}')"
  if [ "$sys_major" -ge 5 ]; then
    msg "   系统 bash 已是 $("$sys_bash" -c 'echo $BASH_VERSION')（$sys_bash），不用另装"
  else
    msg "   系统 bash 是 $("$sys_bash" -c 'echo $BASH_VERSION')，从 conda-forge 安装新版 bash"
    "$MM" install -y -q -r "$MAMBA_ROOT" -n base bash
  fi
fi

if [ -x "$NEW_BASH" ]; then
  ln -sf "$NEW_BASH" "$BIN_DIR/bash"
  msg "   已链接：$BIN_DIR/bash -> $NEW_BASH"
fi

# ---- 5. 配置 bash --------------------------------------------------------
msg "5. 配置 bash"

# 5.1 登录 shell 不是 bash 时改成 bash。
if [ "$OS" = osx ]; then
  login_shell="$(dscl . -read "/Users/$(id -un)" UserShell | awk '{print $2}')"
else
  login_shell="$(getent passwd "$(id -un)" | cut -d: -f7)"
fi

if [ "$(basename "$login_shell")" = bash ]; then
  msg "   登录 shell 已是 bash（$login_shell）"
elif [ "$CHANGE_SHELL" = yes ]; then
  new_shell="$(command -v bash)"
  [ "$OS" = osx ] && new_shell=/bin/bash
  msg "   登录 shell 是 $login_shell，改为 $new_shell（需要输入登录密码）"
  chsh -s "$new_shell" || warn "没能修改登录 shell，请稍后手动运行：chsh -s $new_shell"
else
  warn "登录 shell 是 $login_shell，不是 bash；按设置未修改"
fi

# 5.2 写入 micromamba 的初始化代码。
# macOS 上写进 ~/.bash_profile（2.10.0 实测）；Linux 上按官方文档写进 ~/.bashrc。
"$MM" shell init --shell bash --root-prefix "$MAMBA_ROOT" -q > /dev/null

# 5.3 写入 biobubble 自己的 shell 设置，参照 Biostar Handbook 的 biostar.sh。
# 这个文件每次运行都会重写；个人设置请写在 ~/.biobubble.local.sh。
cat > "$PROFILE" <<EOF
#
# biobubble 的 bash 设置，由 micromamba.sh 生成，重新运行脚本会覆盖本文件。
#

# 把 micromamba 和新版 bash 所在的目录放到 PATH 最前面。
# 已经在 PATH 里但排在后面时，先拿掉再放到最前，保证先找到新版 bash。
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

# ls 显示颜色，文件大小用 K、M、G 表示。macOS 和 Linux 的颜色参数不同。
if [ "$(uname)" = Darwin ]; then
  alias ls='ls -hG'
else
  alias ls='ls -h --color=auto'
fi

# 删除、移动、复制会覆盖文件时，先询问。
alias rm='rm -i'
alias mv='mv -i'
alias cp='cp -i'

# 提示符：第一行是“用户@主机 当前目录”，第二行输入命令。
# 同时登录几台机器时，看主机名就知道在哪台上。
export PS1='\[\e]0;\w\a\]\n\[\e[32m\]\u@\h \[\e[33m\]\w\[\e[0m\]\n\$ '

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

# 5.4 让登录 shell 也读取 ~/.bashrc。
# macOS 的终端每次打开都是登录 shell，只读 ~/.bash_profile。
# Linux 上若没有 ~/.bash_profile，bash 会读 ~/.profile，不能新建 ~/.bash_profile 把它挡住。
if [ "$OS" = osx ] || [ -f "$HOME/.bash_profile" ]; then
  if ! grep -q '\.bashrc' "$HOME/.bash_profile" 2>/dev/null; then
    append_once '[ -f ~/.bashrc ] && source ~/.bashrc' "$HOME/.bash_profile"
  fi
fi

# ---- 6. 完成 -------------------------------------------------------------
msg "6. 完成"
msg "   micromamba 版本：$("$MM" --version)"
msg "   环境根目录：$MAMBA_ROOT"
msg "   请关掉当前终端，新开一个终端窗口，设置才会生效"
msg "   然后用 micromamba create -n <环境名> <软件> 创建分析环境"
