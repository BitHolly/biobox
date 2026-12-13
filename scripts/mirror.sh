#!/usr/bin/env bash
#
# 说明：切换 conda 镜像（官方、清华、北大）
# 分类：环境部署
#
# 用法：
#   bash mirror.sh            在终端里选择
#   bash mirror.sh official   官方地址
#   bash mirror.sh tuna       清华镜像
#   bash mirror.sh pku        北大镜像（仅限教育科研使用）
#
# 注意：
#   会重写整个 ~/.condarc，第一次重写前备份为 ~/.condarc.bak
#   Micromamba 和 conda（miniconda.sh 装的）都读这个文件
#

# 0. 确认用 bash 运行 ----
if [ -z "${BASH_VERSION:-}" ]; then
  echo "# 错误：本脚本要用 bash 运行：bash mirror.sh" >&2
  exit 1
fi

set -euo pipefail

# 设置 ----
CONDARC="$HOME/.condarc"

# 只在终端里用颜色：步骤标题粗体，注意黄色，错误红色。设置 NO_COLOR 时关闭。
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_BOLD=$'\033[1m' C_WARN=$'\033[33m' C_ERR=$'\033[1;31m' C_OFF=$'\033[0m'
else
  C_BOLD="" C_WARN="" C_ERR="" C_OFF=""
fi

msg()  { printf '# %s\n' "$*"; }
step() { printf '%s# %s%s\n' "$C_BOLD" "$*" "$C_OFF"; }
warn() { printf '%s# 注意：%s%s\n' "$C_WARN" "$*" "$C_OFF" >&2; }
die()  { printf '%s# 错误：%s%s\n' "$C_ERR" "$*" "$C_OFF" >&2; exit 1; }

# 1. 选择镜像 ----

# 从菜单运行时没有参数，在终端里让用户选。
[ "$#" -le 1 ] || die "参数过多：$*"
[ "$#" -eq 0 ] || [ -n "$1" ] || die "参数不能为空"
choice="${1:-}"
if [ -z "$choice" ]; then
  [ -t 0 ] || die "指定 official、tuna 或 pku，例如：bash mirror.sh tuna"
  echo "  [1] official  官方地址"
  echo "  [2] tuna      清华镜像"
  echo "  [3] pku       北大镜像（仅限教育科研使用）"
  read -r -p "  输入选项：" n || exit 1
  case "$n" in
    1) choice=official ;;
    2) choice=tuna ;;
    3) choice=pku ;;
    *) die "没有这个选项：$n" ;;
  esac
fi

case "$choice" in
  official) url="" name="官方地址" ;;
  tuna)     url="https://mirrors.tuna.tsinghua.edu.cn/anaconda/cloud" name="清华镜像" ;;
  pku)      url="https://mirrors.pku.edu.cn/anaconda/cloud" name="北大镜像" ;;
  *)        die "只能是 official、tuna 或 pku，现在是：$choice" ;;
esac

# 2. 改写 ~/.condarc ----

# 只在第一次改写前备份，反复切换时备份里始终是最初的配置。
if [ -f "$CONDARC" ] && [ ! -f "$CONDARC.bak" ]; then
  cp "$CONDARC" "$CONDARC.bak"
  msg "原来的配置已备份到 $CONDARC.bak"
fi

# 写法依据（2026-12-09 读取）：channel 顺序和严格优先级按 bioconda 文档；
# 镜像按清华帮助页“仅使用社区频道”一节和北大帮助页，用 custom_channels。
{
  cat <<'EOF'
channels:
  - conda-forge
  - bioconda
channel_priority: strict
show_channel_urls: true
EOF
  if [ -n "$url" ]; then
    printf 'custom_channels:\n  conda-forge: %s\n  bioconda: %s\n' "$url" "$url"
  fi
} > "$CONDARC"

step "已切换到${name}，写入了 $CONDARC"

# 2026-12-09 查到北大镜像没有 bioconda 的 osx-arm64 平台，M 芯片 Mac 上会缺软件。
if [ "$choice" = pku ] && [ "$(uname -s)-$(uname -m)" = Darwin-arm64 ]; then
  warn "北大镜像没有 bioconda 的 osx-arm64 平台，M 芯片 Mac 上建议改用清华镜像"
fi
