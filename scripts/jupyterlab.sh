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
      CONDA_BASE="$("$CONDA_BIN" info --base 2>/dev/null || true)"
      [ -n "$CONDA_BASE" ] || CONDA_BIN=""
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

# 环境 $1 归哪个工具管：conda 根目录里的归 conda，其余归首选工具。
env_tool() {
  if [ -n "$CONDA_BIN" ]; then
    case "$1" in "$CONDA_BASE" | "$CONDA_BASE"/*) echo conda; return 0 ;; esac
  fi
  echo "$TOOL_NAME"
}

# 对环境 $1 运行命令，用管这个环境的工具，如 run_in <环境路径> remove -y jupyterlab。
run_in() {
  local prefix="$1"
  shift
  if [ "$(env_tool "$prefix")" = conda ]; then "$CONDA_BIN" "$@" -p "$prefix"; else run_tool "$@" -p "$prefix"; fi
}

# 把全部环境的路径放进数组 ENVS，Micromamba 和 conda 列出的合在一起，去掉重复的。
load_envs() {
  local out="" p n dup
  ENVS=()
  if [ -n "$MM_BIN" ]; then out="$("$MM_BIN" env list --json -r "$MAMBA_ROOT" 2>/dev/null || true)"; fi
  if [ -n "$CONDA_BIN" ]; then out="$out"$'\n'"$("$CONDA_BIN" env list --json 2>/dev/null || true)"; fi
  while IFS= read -r p; do
    [ -d "$p" ] || continue
    dup=no
    for ((n = 0; n < ${#ENVS[@]}; n++)); do
      if [ "${ENVS[n]}" = "$p" ]; then dup=yes; fi
    done
    if [ "$dup" = no ]; then ENVS+=("$p"); fi
  done <<< "$(sed -n 's/^ *"\(\/[^"]*\)",\{0,1\}$/\1/p' <<< "$out")"
}

# 环境名：两个工具的根目录都叫 base，其余是目录名。
env_name() {
  if [ "$1" = "$ROOT" ] || [ "$1" = "$CONDA_BASE" ]; then echo base; else basename "$1"; fi
}

# 判断 $1 是不是根目录（base 环境），base 不能整个删除。
is_base() { [ "$1" = "$ROOT" ] || [ "$1" = "$CONDA_BASE" ]; }

# 按名字找环境，找到时输出路径。
env_path() {
  local n
  for ((n = 0; n < ${#ENVS[@]}; n++)); do
    if [ "$(env_name "${ENVS[n]}")" = "$1" ]; then echo "${ENVS[n]}"; return 0; fi
  done
  return 1
}

# 按名字或完整路径找环境，路径放进 PREFIX，没找到时 PREFIX 为空。
# Micromamba 和 conda 里可能有同名的环境，两边的根目录也都叫 base，
# 重名时不猜，要求改用完整路径。
find_env() {
  local n hits=0
  PREFIX=""
  for ((n = 0; n < ${#ENVS[@]}; n++)); do
    case "$1" in
      /*) [ "${ENVS[n]}" = "${1%/}" ] || continue ;;
      *) [ "$(env_name "${ENVS[n]}")" = "$1" ] || continue ;;
    esac
    hits=$((hits + 1))
    [ -n "$PREFIX" ] || PREFIX="${ENVS[n]}"
  done
  if [ "$hits" -gt 1 ]; then
    warn "有 $hits 个环境都叫 $1："
    for ((n = 0; n < ${#ENVS[@]}; n++)); do
      if [ "$(env_name "${ENVS[n]}")" = "$1" ]; then msg "   ${ENVS[n]}"; fi
    done
    die "分不清要用哪一个。在菜单里按编号选，或者把 $2 写成环境的完整路径"
  fi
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

# 卸载 ----

# JupyterLab 官方文档没有卸载步骤，这里按安装反着做：
# 移除软件包（或删除整个环境），再按需删除配置和数据目录。
uninstall() {
  local prefix name answer choice n d config_dir data_dir dirs=()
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
  config_dir="$("$prefix/bin/jupyter" --config-dir 2>/dev/null || true)"
  data_dir="$("$prefix/bin/jupyter" --data-dir 2>/dev/null || true)"

  msg "将移除环境 ${name}（${prefix}）里的 JupyterLab"
  read -r -p "# 确认卸载吗？[y/N] " answer || answer=""
  case "$answer" in
    y | Y) ;;
    *) msg "已取消，没有删除任何东西"; exit 0 ;;
  esac

  step "1. 移除 JupyterLab"
  answer=""
  if ! is_base "$prefix"; then
    read -r -p "# 连环境 $name 一起删除吗？环境里的其他软件也会删除 [y/N] " answer || answer=""
  fi
  case "$answer" in
    y | Y)
      run_in "$prefix" env remove -y > /dev/null || die "没能删除环境 ${name}，原因见上方的输出"
      msg "   已删除环境 $name" ;;
    *)
      run_in "$prefix" remove -y jupyterlab > /dev/null || die "没能移除 JupyterLab，原因见上方的输出"
      msg "   已从环境 $name 移除 JupyterLab，环境保留" ;;
  esac

  step "2. 配置和数据目录"
  for d in "$config_dir" "$data_dir"; do
    case "$d" in
      "" | / | "$HOME" | "$HOME/") continue ;;
      /*) if [ -d "$d" ]; then dirs+=("$d"); fi ;;
    esac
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
  if env_path "$DEFAULT_ENV" > /dev/null; then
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
  run_tool create -y -n "$ENV_NAME" -c conda-forge "python=$PYTHON_VERSION" jupyterlab ipykernel
  load_envs
  PREFIX="$(env_path "$ENV_NAME")" || die "环境 $ENV_NAME 建好了，但没有在环境列表里找到"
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
