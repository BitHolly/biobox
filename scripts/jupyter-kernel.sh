#!/usr/bin/env bash
#
# 说明：把一个环境注册成 Jupyter 内核，在 JupyterLab 里选用
# 卸载：删除已注册的内核，可选连对应的环境一起删除
# 分类：软件安装
#
# 适用于 macOS（Apple 芯片）、Windows WSL 和 Linux。
# 要先部署 Micromamba 或 Miniconda。
# 按 IPython 官方文档注册：环境里装 ipykernel，再运行 python -m ipykernel install --user。
# 内核名和显示名默认都用环境名，运行时可以改。同名的内核会被覆盖。
# 内核注册在用户目录里，JupyterLab 装在哪个环境都能看到。
#
# 用法：
#   bash jupyter-kernel.sh               注册内核
#   bash jupyter-kernel.sh --uninstall   删除内核，要在终端里确认
#   bash jupyter-kernel.sh --status      检查有没有已注册的内核，退出码 0 表示有
#
# 环境变量：
#   KERNEL_ENV      要注册的环境名，设置后不再询问，重名时写完整路径
#   KERNEL_NAME     内核名，只能用字母、数字、点、下划线和短横线，默认用环境名
#   KERNEL_DISPLAY  JupyterLab 里显示的名字，默认用环境名
#   CONDA_TOOL      只用 micromamba 或只用 conda，默认两个都用，新建环境用 Micromamba
#   BIN_DIR         Micromamba 程序所在目录，默认 ~/.local/bin
#   MAMBA_ROOT      Micromamba 的环境根目录，默认 ~/micromamba
#   MC_ROOT         Miniconda 的安装目录，默认 ~/miniconda3
#

# 0. 确认用 bash 运行 ----
if [ -z "${BASH_VERSION:-}" ]; then
  echo "# 错误：本脚本要用 bash 运行：bash jupyter-kernel.sh" >&2
  exit 1
fi

set -euo pipefail

# 设置 ----
KERNEL_ENV="${KERNEL_ENV:-}"
KERNEL_NAME="${KERNEL_NAME:-}"
KERNEL_DISPLAY="${KERNEL_DISPLAY:-}"
CONDA_TOOL="${CONDA_TOOL:-}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
MAMBA_ROOT="${MAMBA_ROOT:-${MAMBA_ROOT_PREFIX:-$HOME/micromamba}}"
MC_ROOT="${MC_ROOT:-$HOME/miniconda3}"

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

case "$CONDA_TOOL" in
  "" | micromamba | conda) ;;
  *) die "CONDA_TOOL 只能是 micromamba 或 conda，现在是：$CONDA_TOOL" ;;
esac

# conda 工具和环境 ----

# 找 Micromamba 和 conda，两个都找：环境可能分别是用它们建的。
# 程序记在 MM_BIN 和 CONDA_BIN，conda 的根目录记在 CONDA_BASE。
# 新建环境、列出环境用首选工具（先 Micromamba，后 conda），记在 TOOL、TOOL_NAME 和 ROOT。
# 先看部署脚本的默认位置，再看 PATH。type -P 只找程序文件，不会找到 shell 函数。
find_tool() {
  MM_BIN="" CONDA_BIN="" CONDA_BASE="" TOOL="" TOOL_NAME="" ROOT=""
  if [ "$CONDA_TOOL" != conda ]; then
    if [ -x "$BIN_DIR/micromamba" ]; then MM_BIN="$BIN_DIR/micromamba"; else MM_BIN="$(type -P micromamba || true)"; fi
  fi
  if [ "$CONDA_TOOL" != micromamba ]; then
    if [ -x "$MC_ROOT/bin/conda" ]; then CONDA_BIN="$MC_ROOT/bin/conda"; else CONDA_BIN="$(type -P conda || true)"; fi
    if [ -n "$CONDA_BIN" ]; then
      CONDA_BASE="$("$CONDA_BIN" info --base)" || die "无法查询 conda 根目录"
      [ -d "$CONDA_BASE" ] || die "找不到 conda 根目录：$CONDA_BASE"
    fi
  fi
  if [ -n "$MM_BIN" ]; then TOOL="$MM_BIN" TOOL_NAME=micromamba ROOT="$MAMBA_ROOT"
  elif [ -n "$CONDA_BIN" ]; then TOOL="$CONDA_BIN" TOOL_NAME=conda ROOT="$CONDA_BASE"
  else return 1
  fi
}

# 运行首选工具。Micromamba 要指明根目录，脚本里没有终端的初始化设置。
run_tool() {
  if [ "$TOOL_NAME" = micromamba ]; then "$TOOL" "$@" -r "$ROOT"; else "$TOOL" "$@"; fi
}

# 两个工具共用环境登记文件。用目录身份比较，兼容软链接、末尾的 / 和大小写差异。
is_base() {
  [ "$1" -ef "$MAMBA_ROOT" ] || [ "$1" -ef "$MC_ROOT" ] || [ "$1" -ef "$CONDA_BASE" ]
}

env_tool() {
  if [ -n "$CONDA_BIN" ] && { [ "$1" -ef "$CONDA_BASE" ] || [ "$(dirname "$1")" -ef "$CONDA_BASE/envs" ]; }; then
    echo conda
  else
    echo "$TOOL_NAME"
  fi
}

# 对环境 $1 运行命令，用管这个环境的工具，如 run_in <环境路径> remove -y jupyterlab。
run_in() {
  local prefix="$1"
  shift
  if [ "$(env_tool "$prefix")" = conda ]; then "$CONDA_BIN" "$@" -p "$prefix"; else run_tool "$@" -p "$prefix"; fi
}

# 只取工具返回的指定路径数组。纯 Micromamba 环境可能还没有 Python 或 jq。
# 不接受不完整的数组或无法识别的转义，解析失败不能当成没有环境。
path_array() {
  # conda 会把中文路径写成 Unicode 转义，用它自带的 Python 解码。
  if [ -n "$CONDA_BASE" ] && [ -x "$CONDA_BASE/bin/python" ]; then
    "$CONDA_BASE/bin/python" -I -c '
import json, sys
paths = json.load(sys.stdin)[sys.argv[1]]
if not isinstance(paths, list):
    sys.exit(1)
for p in paths:
    if not isinstance(p, str) or not p.startswith("/") or any(c in p for c in "\r\n\0"):
        sys.exit(1)
    print(p)
' "$1"
    return
  fi
  awk -v key="$1" '
    { json = json $0 " " }
    END {
      if (json !~ /^[[:space:]]*\{/ || json !~ /\}[[:space:]]*$/ ||
          !match(json, "\"" key "\"[[:space:]]*:[[:space:]]*\\[")) exit 1
      s = substr(json, RSTART + RLENGTH)
      sub(/^[[:space:]]*/, "", s)
      if (s ~ /^\]/) exit 0
      while (match(s, /^"\/[^"\\]*"/)) {
        print substr(s, 2, RLENGTH - 2)
        s = substr(s, RLENGTH + 1)
        if (s ~ /^[[:space:]]*\]/) exit 0
        if (!sub(/^[[:space:]]*,[[:space:]]*/, "", s)) exit 1
      }
      exit 1
    }'
}

env_dirs() {
  local info key
  if [ "$1" = conda ]; then
    key=envs_dirs
    info="$("$CONDA_BIN" info --json)" || return 1
  else
    key="envs directories"
    info="$("$MM_BIN" info --json -r "$MAMBA_ROOT")" || return 1
  fi
  path_array "$key" <<< "$info"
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

# 只删除已知环境目录下的独立环境。共享登记文件里也可能有另一套发行版的根目录。
can_remove_env() {
  local parent dirs d
  is_base "$1" && return 1
  can_delete_dir "$1" || return 1
  [ -f "$1/conda-meta/history" ] && [ ! -d "$1/envs" ] && [ ! -L "$1" ] || return 1
  parent="$(dirname "$1")"
  dirs="$(env_dirs "$(env_tool "$1")")" || return 1
  while IFS= read -r d; do
    if [ "$parent" -ef "$d" ]; then return 0; fi
  done <<< "$dirs"
  return 1
}

remove_env() {
  run_in "$1" env remove -y || die "没能删除环境 $1"
  [ ! -e "$1/conda-meta/history" ] && [ ! -e "$1/bin/jupyter-lab" ] || die "环境 $1 仍然存在"
}

add_envs() {
  local paths p n parent
  paths="$(path_array envs <<< "$1")" || die "无法解析环境列表，已停止操作"
  while IFS= read -r p; do
    [ -d "$p" ] || continue
    parent="$(dirname "$p")"
    case "$CONDA_TOOL" in
      micromamba) if [ "$p" -ef "$MC_ROOT" ] || [ "$parent" -ef "$MC_ROOT/envs" ]; then continue; fi ;;
      conda) if [ "$p" -ef "$MAMBA_ROOT" ] || [ "$parent" -ef "$MAMBA_ROOT/envs" ]; then continue; fi ;;
    esac
    for ((n = 0; n < ${#ENVS[@]}; n++)); do
      if [ "${ENVS[n]}" -ef "$p" ]; then continue 2; fi
    done
    ENVS+=("$p")
  done <<< "$paths"
}

load_envs() {
  local out
  ENVS=()
  if [ -n "$MM_BIN" ]; then
    out="$("$MM_BIN" env list --json -r "$MAMBA_ROOT")" || die "无法查询 Micromamba 环境列表"
    add_envs "$out"
  fi
  if [ -n "$CONDA_BIN" ]; then
    out="$("$CONDA_BIN" env list --json)" || die "无法查询 conda 环境列表"
    add_envs "$out"
  fi
}

env_name() {
  if is_base "$1"; then echo base; else basename "$1"; fi
}

# 名字按文件系统的规则比较，避免在不区分大小写的卷上把 Jupyter 当成新环境。
matches_env() {
  case "$2" in
    /*) [ "$1" -ef "$2" ] ;;
    */* | . | ..) return 1 ;;
    *) if is_base "$1"; then [ "$2" = base ]; else [ "$1" -ef "$(dirname "$1")/$2" ]; fi ;;
  esac
}

# 按名字或完整路径找环境，路径放进 PREFIX，没找到时 PREFIX 为空。
# Micromamba 和 conda 里可能有同名的环境，两边的根目录也都叫 base，
# 重名时不猜，要求改用完整路径。
find_env() {
  local n hits=0
  PREFIX=""
  for ((n = 0; n < ${#ENVS[@]}; n++)); do
    matches_env "${ENVS[n]}" "$1" || continue
    hits=$((hits + 1))
    [ -n "$PREFIX" ] || PREFIX="${ENVS[n]}"
  done
  if [ "$hits" -gt 1 ]; then
    warn "有 $hits 个环境都叫 $1："
    for ((n = 0; n < ${#ENVS[@]}; n++)); do
      if matches_env "${ENVS[n]}" "$1"; then msg "   ${ENVS[n]}"; fi
    done
    die "分不清要用哪一个。在菜单里按编号选，或者把 $2 写成环境的完整路径"
  fi
}

# 判断 $1 是不是 1 到 $2 之间的编号。
is_choice() { [[ "$1" =~ ^[1-9][0-9]{0,2}$ ]] && [ "$1" -le "$2" ]; }

# 已注册的内核 ----

# 找一个能用的 jupyter 命令，记在 JUPYTER。装了 ipykernel 的环境里都有。
find_jupyter() {
  local n
  JUPYTER=""
  for ((n = 0; n < ${#ENVS[@]}; n++)); do
    if [ -x "${ENVS[n]}/bin/jupyter" ]; then JUPYTER="${ENVS[n]}/bin/jupyter"; return 0; fi
  done
  return 1
}

# 用户目录里放内核的位置，记在 KERNEL_DIR。
# 数据目录的位置随系统和 jupyter_core 的版本变化，能问 jupyter 就问它。
# 问不到时用官方文档里的默认位置。
find_kernel_dir() {
  local data=""
  if [ -n "${JUPYTER:-}" ]; then data="$("$JUPYTER" --data-dir 2>/dev/null || true)"; fi
  if [ -z "$data" ]; then
    if [ -n "${JUPYTER_DATA_DIR:-}" ]; then data="$JUPYTER_DATA_DIR"
    elif [ "$(uname -s)" = Darwin ]; then data="$HOME/Library/Jupyter"
    else data="${XDG_DATA_HOME:-$HOME/.local/share}/jupyter"
    fi
  fi
  KERNEL_DIR="$data/kernels"
}

# 把用户目录里的内核名放进数组 KERNELS。
load_kernels() {
  local d
  KERNELS=()
  for d in "$KERNEL_DIR"/*/; do
    if [ -f "${d}kernel.json" ]; then KERNELS+=("$(basename "$d")"); fi
  done
}

# 从 kernel.json 里取显示名。中文在文件里写成 \uXXXX，要用 Python 解码；
# 没有 Python 时照原样显示。
kernel_display() {
  local f="$KERNEL_DIR/$1/kernel.json" py="${JUPYTER:+$(dirname "$JUPYTER")/python}"
  if [ -n "$py" ] && [ -x "$py" ]; then
    "$py" -c 'import json, sys; print(json.load(open(sys.argv[1]))["display_name"])' "$f" 2>/dev/null && return 0
  fi
  sed -n 's/.*"display_name": *"\(.*\)".*/\1/p' "$f"
}

# 从 kernel.json 里取内核所在的环境：argv 的第一项是 <环境>/bin/python。
# 取不到或不是这种写法时输出为空。
kernel_env() {
  local py
  py="$(awk '/"argv"/ { getline; gsub(/^[ \t]*"|",?[ \t]*$/, ""); print; exit }' "$KERNEL_DIR/$1/kernel.json")"
  case "$py" in
    /*/bin/python*) dirname "$(dirname "$py")" ;;
  esac
}

# 检查有没有已注册的内核 ----
installed() {
  if find_tool; then
    load_envs
    find_jupyter || true
  fi
  find_kernel_dir
  load_kernels
  [ ${#KERNELS[@]} -gt 0 ]
}

# 删除内核 ----

# 只删除菜单里选中的用户内核。按名字调用 jupyter 会找到其他目录下的同名内核。
uninstall() {
  local n choice answer name prefix ename in_list
  [ -t 0 ] || die "删除内核要在终端里运行并确认"

  if ! installed; then
    msg "没有已注册的内核，不用删除"
    exit 0
  fi

  title "删除 Jupyter 内核"
  printf '#\n'
  msg "已注册的内核（${KERNEL_DIR}）："
  for ((n = 0; n < ${#KERNELS[@]}; n++)); do
    prefix="$(kernel_env "${KERNELS[n]}")"
    msg "   [$((n + 1))] ${KERNELS[n]}  显示名：$(kernel_display "${KERNELS[n]}")  环境：${prefix:-未知}"
  done
  read -r -p "# 输入要删除的内核的编号，直接回车取消：" choice || choice=""
  if [ -z "$choice" ]; then msg "已取消，没有删除任何东西"; exit 0; fi
  is_choice "$choice" ${#KERNELS[@]} || die "没有这个选项：$choice"
  name="${KERNELS[choice - 1]}"
  prefix="$(kernel_env "$name")"

  read -r -p "# 删除内核 $name 吗？[y/N] " answer || answer=""
  case "$answer" in
    y | Y) ;;
    *) msg "已取消，没有删除任何东西"; exit 0 ;;
  esac

  step "1. 删除内核"
  case "$name" in "" | . | .. | */*) die "内核名不合法：$name" ;; esac
  [ -f "$KERNEL_DIR/$name/kernel.json" ] || die "找不到选中的内核：$name"
  rm -rf "${KERNEL_DIR:?}/$name"
  msg "   已删除内核 $name"

  # 只有 conda 工具管理的环境才问要不要删，base 不删。
  step "2. 内核对应的环境"
  in_list=no
  if [ -n "$prefix" ] && [ -n "${TOOL:-}" ] && can_remove_env "$prefix"; then
    for ((n = 0; n < ${#ENVS[@]}; n++)); do
      if [ "${ENVS[n]}" -ef "$prefix" ]; then in_list=yes; fi
    done
  fi
  if [ "$in_list" = no ]; then
    msg "   保留"
  else
    ename="$(env_name "$prefix")"
    read -r -p "# 连环境 ${ename}（${prefix}）一起删除吗？环境里的全部软件都会删除 [y/N] " answer || answer=""
    case "$answer" in
      y | Y)
        remove_env "$prefix"
        msg "   已删除环境 $ename" ;;
      *) msg "   保留环境 $ename" ;;
    esac
  fi

  title "内核 $name 已删除"
  printf '#\n'
}

# 不认识的参数要报错：写错的 --uninstall 不能被当成注册。
[ "$#" -le 1 ] || die "参数过多：$*"
[ "$#" -eq 0 ] || [ -n "$1" ] || die "参数不能为空"
case "${1:-}" in
  "") ;;
  --uninstall) uninstall; exit 0 ;;
  --status) if installed; then msg "有已注册的内核"; exit 0; else msg "没有已注册的内核"; exit 1; fi ;;
  *) die "不认识的参数：$1。用法：bash jupyter-kernel.sh [--uninstall | --status]" ;;
esac

# 1. 检查 conda 工具 ----
title "注册 Jupyter 内核"
step "1. 检查 conda 工具"

find_tool || die "找不到 Micromamba 或 conda。先运行 biobubble micromamba 或 biobubble miniconda"
[ -z "$MM_BIN" ] || msg "   Micromamba：$MM_BIN"
[ -z "$CONDA_BIN" ] || msg "   conda：$CONDA_BIN"
load_envs

# 2. 选择环境 ----
step "2. 选择环境"

if [ -n "$KERNEL_ENV" ]; then
  find_env "$KERNEL_ENV" KERNEL_ENV
  [ -n "$PREFIX" ] || die "没有这个环境：$KERNEL_ENV"
elif [ -t 0 ]; then
  for ((n = 0; n < ${#ENVS[@]}; n++)); do
    msg "   [$((n + 1))] $(env_name "${ENVS[n]}")  ${ENVS[n]}"
  done
  read -r -p "# 输入要注册的环境的编号：" choice || choice=""
  is_choice "$choice" ${#ENVS[@]} || die "没有这个选项：$choice"
  PREFIX="${ENVS[choice - 1]}"
else
  die "不在终端里运行时，用 KERNEL_ENV 指定环境，例如 KERNEL_ENV=rnaseq bash jupyter-kernel.sh"
fi
ENV_NAME="$(env_name "$PREFIX")"
msg "   环境 ${ENV_NAME}：$PREFIX"

# 3. 内核名和显示名 ----
step "3. 内核名和显示名"

# 内核名是 Jupyter 内部用的，官方规定只能用 ASCII 字母、数字、点、下划线和短横线。
# 显示名是 JupyterLab 菜单里看到的名字，可以用中文和空格。
if [ -z "$KERNEL_NAME" ] && [ -t 0 ]; then
  read -r -p "# 内核名，直接回车用 ${ENV_NAME}：" KERNEL_NAME || KERNEL_NAME=""
fi
[ -n "$KERNEL_NAME" ] || KERNEL_NAME="$ENV_NAME"
case "$KERNEL_NAME" in . | ..) die "内核名不能是 . 或 .." ;; esac
[[ "$KERNEL_NAME" =~ ^[A-Za-z0-9._-]+$ ]] || die "内核名只能用字母、数字、点、下划线和短横线，现在是：$KERNEL_NAME"

if [ -z "$KERNEL_DISPLAY" ] && [ -t 0 ]; then
  read -r -p "# 显示名，直接回车用 ${ENV_NAME}：" KERNEL_DISPLAY || KERNEL_DISPLAY=""
fi
[ -n "$KERNEL_DISPLAY" ] || KERNEL_DISPLAY="$ENV_NAME"
msg "   内核名：${KERNEL_NAME}，显示名：$KERNEL_DISPLAY"

# 4. 安装 ipykernel ----
step "4. 安装 ipykernel"

if "$PREFIX/bin/python" -c 'import ipykernel' 2>/dev/null; then
  msg "   已安装，跳过"
else
  run_in "$PREFIX" install -y -c conda-forge ipykernel
fi

# 5. 注册内核 ----
step "5. 注册内核"

find_jupyter || true
find_kernel_dir
if [ -f "$KERNEL_DIR/$KERNEL_NAME/kernel.json" ]; then
  msg "   已有同名内核，覆盖"
fi
"$PREFIX/bin/python" -m ipykernel install --user --name "$KERNEL_NAME" --display-name "$KERNEL_DISPLAY" > /dev/null

# 6. 完成 ----
title "内核 $KERNEL_NAME 注册完成"
msg "位置：$KERNEL_DIR/$KERNEL_NAME"
msg "重新打开 JupyterLab 启动页后，选择内核 $KERNEL_DISPLAY"
printf '#\n'
