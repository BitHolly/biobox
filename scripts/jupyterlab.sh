#!/usr/bin/env bash
#
# 说明：安装 JupyterLab，可装进已有环境或新建环境
# 卸载：移除 JupyterLab，可选删除所在环境、配置和数据目录
# 分类：软件安装
#
# 适用于 macOS（Apple 芯片）、Windows WSL 和 Linux。
# 要先部署 Micromamba 或 Miniconda。
# 按 JupyterLab 官方文档，从 conda-forge 安装。
# 运行时选择装进哪个环境；直接回车，装进环境 jupyter，没有这个环境时新建。
#
# 用法：
#   bash jupyterlab.sh               安装
#   bash jupyterlab.sh --uninstall   卸载，要在终端里确认
#   bash jupyterlab.sh --status      检查是否已安装，退出码 0 表示已安装
#
# 环境变量：
#   JUPYTER_ENV     环境名，设置后不再询问，没有这个环境时新建，重名时写完整路径
#   PYTHON_VERSION  新建环境时的 Python 版本，默认 3.13
#   CONDA_TOOL      只用 micromamba 或只用 conda，默认两个都用，新建环境用 Micromamba
#   BIN_DIR         Micromamba 程序所在目录，默认 ~/.local/bin
#   MAMBA_ROOT      Micromamba 的环境根目录，默认 ~/micromamba
#   MC_ROOT         Miniconda 的安装目录，默认 ~/miniconda3
#

# 0. 确认用 bash 运行 ----
if [ -z "${BASH_VERSION:-}" ]; then
  echo "# 错误：本脚本要用 bash 运行：bash jupyterlab.sh" >&2
  exit 1
fi

set -euo pipefail

# 设置 ----
DEFAULT_ENV=jupyter
# ipykernel 7 要求 Python 3.11 及以上；3.13 的软件包覆盖全，官方支持到 2029 年 10 月。
DEFAULT_PYTHON=3.13

JUPYTER_ENV="${JUPYTER_ENV:-}"
PYTHON_VERSION="${PYTHON_VERSION:-}"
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

# create -y 可能先删除同名环境。检查所有候选目录，独占新目录后用 -p 指定它。
reserve_prefix() {
  local dirs d
  dirs="$(env_dirs "$TOOL_NAME")" || die "无法读取环境目录"
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    if [ -e "$d/$1" ] || [ -L "$d/$1" ]; then
      die "环境列表里没有 $1，但 $d/$1 已存在。请检查目录或换一个名字"
    fi
  done <<< "$dirs"
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    mkdir -p "$d" 2>/dev/null && [ -w "$d" ] || continue
    PREFIX="$d/$1"
    mkdir "$PREFIX" || die "无法创建新目录 $PREFIX，已停止安装"
    return 0
  done <<< "$dirs"
  die "没有可写的环境目录"
}

# 判断 $1 是不是 1 到 $2 之间的编号。
is_choice() { [[ "$1" =~ ^[1-9][0-9]{0,2}$ ]] && [ "$1" -le "$2" ]; }

# 检查装没装 ----

# 装了 JupyterLab 的环境放进数组 LAB_ENVS。
# PATH 里还有不属于这些环境的 jupyter-lab 时，位置记在 OTHER_LAB：
# 它可能是 pip 装的，或者在本脚本管不到的 conda 里。
# 两样有一样就算已安装。
installed() {
  local n
  LAB_ENVS=() OTHER_LAB=""
  if find_tool; then
    load_envs
    for ((n = 0; n < ${#ENVS[@]}; n++)); do
      if [ -x "${ENVS[n]}/bin/jupyter-lab" ]; then LAB_ENVS+=("${ENVS[n]}"); fi
    done
  fi
  OTHER_LAB="$(type -P jupyter-lab || true)"
  for ((n = 0; n < ${#LAB_ENVS[@]}; n++)); do
    if [ "$OTHER_LAB" = "${LAB_ENVS[n]}/bin/jupyter-lab" ]; then OTHER_LAB=""; fi
  done
  [ ${#LAB_ENVS[@]} -gt 0 ] || [ -n "$OTHER_LAB" ]
}

# 说明 PATH 里那个不属于任何环境的 jupyter-lab：本脚本不能卸载它。
# 自己没有写权限的（如 /usr/local/bin 里的）是系统级安装，归管理员管；
# 其余的多半是用 pip 装的，脚本第一行写着它用的 Python，据此给出卸载命令。
show_other_lab() {
  local py
  msg "PATH 里的 JupyterLab 不在 Micromamba 和 conda 列出的环境里：$OTHER_LAB"
  if [ ! -w "$OTHER_LAB" ]; then
    msg "   它是系统级安装，由管理员管理，本脚本不卸载它"
    msg "   它不影响在自己的环境里另装一份：运行 biobubble jupyterlab"
    return 0
  fi
  msg "   本脚本不能卸载它"
  py="$(sed -n '1s/^#! *//p' "$OTHER_LAB" 2>/dev/null || true)"
  case "$py" in
    /*) msg "   如果是用 pip 装的，运行：${py%% *} -m pip uninstall jupyterlab" ;;
    *)  msg "   如果是用 pip 装的，运行 pip uninstall jupyterlab" ;;
  esac
}

# 启动文件也可能来自 pip。只有安装记录能确认环境管理器管理这个包。
has_lab_record() {
  local record
  for record in "$1"/conda-meta/jupyterlab-[0-9]*.json; do
    if [ -f "$record" ] && grep -Eq '"name"[[:space:]]*:[[:space:]]*"jupyterlab"' "$record"; then
      return 0
    fi
  done
  return 1
}

# 自定义目录可能还放着其他文件。只清理用户目录里 Jupyter 专用的标准目录。
cleanup_dir() {
  local home dir
  [ -d "$1" ] && [ ! -L "$1" ] || return 1
  home="$(cd -P "$HOME" && pwd -P)" || return 1
  dir="$(cd -P "$1" && pwd -P)" || return 1
  case "$dir" in
    "$home/.jupyter" | "$home/.config/jupyter" | "$home/.local/share/jupyter" | \
    "$home/Library/Jupyter" | "$home/Library/Application Support/Jupyter") printf '%s\n' "$dir" ;;
    *) return 1 ;;
  esac
}

# 卸载 ----

# JupyterLab 官方文档没有卸载步骤，这里按安装反着做：
# 移除软件包（或删除整个环境），再按需删除配置和数据目录。
uninstall() {
  local prefix name answer choice n d path config_dir data_dir dirs=()
  [ -t 0 ] || die "卸载要在终端里运行并确认"

  if ! installed; then
    msg "没有找到 JupyterLab，不用卸载"
    exit 0
  fi

  title "卸载 JupyterLab"
  printf '#\n'
  if [ -n "$OTHER_LAB" ]; then
    show_other_lab
    if [ ${#LAB_ENVS[@]} -eq 0 ]; then printf '#\n'; exit 0; fi
    printf '#\n'
  fi
  if [ ${#LAB_ENVS[@]} -eq 1 ]; then
    prefix="${LAB_ENVS[0]}"
  else
    msg "这些环境里装了 JupyterLab："
    for ((n = 0; n < ${#LAB_ENVS[@]}; n++)); do
      msg "   [$((n + 1))] $(env_name "${LAB_ENVS[n]}")  ${LAB_ENVS[n]}"
    done
    read -r -p "# 输入编号：" choice || choice=""
    is_choice "$choice" ${#LAB_ENVS[@]} || die "没有这个选项：$choice"
    prefix="${LAB_ENVS[choice - 1]}"
  fi
  name="$(env_name "$prefix")"

  # 配置和数据目录的位置随系统和版本变化，趁 jupyter 还在先问它。
  config_dir="$("$prefix/bin/jupyter" --config-dir 2>/dev/null)" || config_dir=""
  data_dir="$("$prefix/bin/jupyter" --data-dir 2>/dev/null)" || data_dir=""

  msg "将移除环境 ${name}（${prefix}）里的 JupyterLab"
  read -r -p "# 确认卸载吗？[y/N] " answer || answer=""
  case "$answer" in
    y | Y) ;;
    *) msg "已取消，没有删除任何东西"; exit 0 ;;
  esac

  step "1. 移除 JupyterLab"
  answer=""
  if can_remove_env "$prefix"; then
    read -r -p "# 连环境 $name 一起删除吗？环境里的其他软件也会删除 [y/N] " answer || answer=""
  fi
  case "$answer" in
    y | Y)
      remove_env "$prefix"
      msg "   已删除环境 $name" ;;
    *)
      has_lab_record "$prefix" || die "找不到 JupyterLab 的 conda 安装记录。若用 pip 安装，请在这个环境里运行 python -m pip uninstall jupyterlab"
      run_in "$prefix" remove -y jupyterlab || die "没能移除 JupyterLab，原因见上方的输出"
      if [ -e "$prefix/bin/jupyter-lab" ] || has_lab_record "$prefix"; then
        die "环境里仍有 JupyterLab，已停止清理配置和数据"
      fi
      msg "   已从环境 $name 移除 JupyterLab，环境保留" ;;
  esac

  step "2. 配置和数据目录"
  for d in "$config_dir" "$data_dir"; do
    [ -d "$d" ] || continue
    if path="$(cleanup_dir "$d")"; then
      [ "$path" = "${dirs[0]:-}" ] || dirs+=("$path")
    else
      warn "保留非标准目录或链接：$d"
    fi
  done
  if [ ${#dirs[@]} -eq 0 ]; then
    msg "   没有找到，跳过"
  else
    for d in "${dirs[@]}"; do msg "   $d"; done
    read -r -p "# 也删除吗？里面有 JupyterLab 的设置和已注册的内核 [y/N] " answer || answer=""
    case "$answer" in
      y | Y) rm -rf "${dirs[@]}"; msg "   已删除" ;;
      *)     msg "   保留" ;;
    esac
  fi

  title "JupyterLab 卸载完成"
  printf '#\n'
}

# 不认识的参数要报错：写错的 --uninstall 不能被当成安装。
[ "$#" -le 1 ] || die "参数过多：$*"
[ "$#" -eq 0 ] || [ -n "$1" ] || die "参数不能为空"
case "${1:-}" in
  "") ;;
  --uninstall) uninstall; exit 0 ;;
  --status) if installed; then msg "已安装"; exit 0; else msg "未安装"; exit 1; fi ;;
  *) die "不认识的参数：$1。用法：bash jupyterlab.sh [--uninstall | --status]" ;;
esac

# 1. 检查 conda 工具 ----
title "安装 JupyterLab"
step "1. 检查 conda 工具"

find_tool || die "找不到 Micromamba 或 conda。先运行 biobubble micromamba 或 biobubble miniconda"
[ -z "$MM_BIN" ] || msg "   Micromamba：$MM_BIN"
[ -z "$CONDA_BIN" ] || msg "   conda：$CONDA_BIN"
load_envs

# 2. 选择环境 ----
step "2. 选择环境"

# 环境名只用字母、数字、点、下划线和短横线。
check_name() {
  case "$1" in . | .. | base | root) die "不能用 $1 新建环境" ;; esac
  [[ "$1" =~ ^[A-Za-z0-9._-]+$ ]] || die "环境名只能用字母、数字、点、下划线和短横线，现在是：$1"
}

ENV_NAME=""
PREFIX=""
if [ -n "$JUPYTER_ENV" ]; then
  ENV_NAME="$JUPYTER_ENV"
elif [ -t 0 ]; then
  for ((n = 0; n < ${#ENVS[@]}; n++)); do
    note=""
    [ -x "${ENVS[n]}/bin/jupyter-lab" ] && note="  已装 JupyterLab"
    msg "   [$((n + 1))] $(env_name "${ENVS[n]}")  ${ENVS[n]}$note"
  done
  msg "   [n] 新建环境"
  found=no
  for ((n = 0; n < ${#ENVS[@]}; n++)); do
    if matches_env "${ENVS[n]}" "$DEFAULT_ENV"; then found=yes; break; fi
  done
  if [ "$found" = yes ]; then
    hint="装进已有的环境 $DEFAULT_ENV"
  else
    hint="新建环境 $DEFAULT_ENV"
  fi
  read -r -p "# 输入选项，直接回车则${hint}：" choice || choice=""
  case "$choice" in
    "") ENV_NAME="$DEFAULT_ENV" ;;
    n | N)
      read -r -p "# 新环境的名字，直接回车用 ${DEFAULT_ENV}：" ENV_NAME || ENV_NAME=""
      [ -n "$ENV_NAME" ] || ENV_NAME="$DEFAULT_ENV" ;;
    *)
      is_choice "$choice" ${#ENVS[@]} || die "没有这个选项：$choice"
      PREFIX="${ENVS[choice - 1]}" ;;
  esac
else
  ENV_NAME="$DEFAULT_ENV"
fi
# 按编号选的环境已经有路径，不再按名字找，否则重名时会找到另一个工具的环境。
if [ -z "$PREFIX" ]; then
  find_env "$ENV_NAME" JUPYTER_ENV
  case "$ENV_NAME" in
    /*) [ -n "$PREFIX" ] || die "没有这个环境：$ENV_NAME" ;;
  esac
fi

if [ -n "$PREFIX" ]; then
  ENV_NAME="$(env_name "$PREFIX")"
  msg "   装进已有的环境 ${ENV_NAME}：$PREFIX"
  [ -z "$PYTHON_VERSION" ] || warn "环境已存在，PYTHON_VERSION 没有生效"
else
  if [ -z "$PYTHON_VERSION" ] && [ -t 0 ]; then
    read -r -p "# Python 版本，直接回车用 ${DEFAULT_PYTHON}：" PYTHON_VERSION || PYTHON_VERSION=""
  fi
  check_name "$ENV_NAME"
  [ -n "$PYTHON_VERSION" ] || PYTHON_VERSION="$DEFAULT_PYTHON"
  [[ "$PYTHON_VERSION" =~ ^3\.[0-9]+(\.[0-9]+)?$ ]] || die "Python 版本写成 3.13 这样的形式，现在是：$PYTHON_VERSION"
  msg "   新建环境 ${ENV_NAME}，Python $PYTHON_VERSION"
fi

# 3. 安装 ----
step "3. 安装 JupyterLab"

# 官方文档的安装命令是 conda install -c conda-forge jupyterlab。
# 同时装上 ipykernel，这个环境自己的 Python 才能在 JupyterLab 里运行。
if [ -z "$PREFIX" ]; then
  reserve_prefix "$ENV_NAME"
  if ! run_tool create -y -p "$PREFIX" -c conda-forge "python=$PYTHON_VERSION" jupyterlab ipykernel; then
    rmdir "$PREFIX" 2>/dev/null || true
    die "没能创建环境 $ENV_NAME"
  fi
elif [ -x "$PREFIX/bin/jupyter-lab" ]; then
  msg "   已安装 JupyterLab $("$PREFIX/bin/jupyter-lab" --version)，跳过。要升级，运行 $(env_tool "$PREFIX") update -p $PREFIX jupyterlab"
else
  run_in "$PREFIX" install -y -c conda-forge jupyterlab ipykernel
fi
[ -x "$PREFIX/bin/jupyter-lab" ] || die "安装结束了，但没有找到 $PREFIX/bin/jupyter-lab"

# 4. 完成 ----
title "JupyterLab $("$PREFIX/bin/jupyter-lab" --version) 安装完成"
msg "环境：${ENV_NAME}（${PREFIX}）"
msg "启动："
# 环境不在工具默认的 envs 目录里时，要用路径进入。
case "$PREFIX" in
  "$ROOT" | "$ROOT/envs/$ENV_NAME" | "$CONDA_BASE" | "$CONDA_BASE/envs/$ENV_NAME") msg "   $(env_tool "$PREFIX") activate $ENV_NAME" ;;
  *) msg "   $(env_tool "$PREFIX") activate $PREFIX" ;;
esac
msg "   jupyter lab"
msg "要在 JupyterLab 里使用其他环境，运行 biobubble jupyter-kernel 注册内核"
printf '#\n'
