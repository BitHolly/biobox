# biobubble 工具箱

biobubble 工具箱用一个命令 `biobubble` 管理电脑上常用工具的安装和配置脚本，例如部署 micromamba。它支持 Apple 芯片的 Mac、WSL 和 Linux 服务器，新机器上只需要 bash 和 curl。

## 安装

在新机器上运行：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/OWNER/REPO/main/biobubble.sh)
```

`OWNER/REPO` 是工具箱所在的 GitHub 仓库，和 `biobubble.sh` 开头的 `BB_REPO` 一致。在命令末尾加上脚本名，装好后会直接运行这个脚本，例如在末尾加 `micromamba`。

工具箱装在 `~/.local/share/biobubble/`，命令是指向 `biobubble.sh` 的链接 `~/.local/bin/biobubble`，安装不需要 sudo。机器上有 git 时用 `git clone` 安装；没有 git 时下载压缩包，因为新 Mac 在装命令行工具之前没有可用的 git。

`~/.local/bin` 不在 PATH 里时，先用完整路径 `~/.local/bin/biobubble` 运行。运行一次 `micromamba` 脚本后，它会把这个目录加进 PATH，新开终端即可直接用 `biobubble`。

## 常用命令

| 命令 | 作用 |
| --- | --- |
| `biobubble` | 在终端里打开菜单，选编号运行脚本；输出到管道时只列出脚本 |
| `biobubble help` | 列出所有脚本 |
| `biobubble <脚本> [参数]` | 运行 `scripts/<脚本>.sh`，参数原样传给脚本 |
| `biobubble help <脚本>` | 显示脚本开头的说明和可设置的环境变量 |
| `biobubble update` | 更新工具箱：git 安装的运行 `git pull`，压缩包安装的重新下载 |

## 新增脚本

在 `scripts/` 里新建 `<名字>.sh`，开头写一行说明：

```bash
#!/usr/bin/env bash
#
# 说明：一句话说明这个脚本做什么
```

`biobubble` 列出脚本时读取“说明”这一行，`biobubble help` 显示开头的整段注释。提交并推送到 GitHub 后，各台机器运行 `biobubble update` 就能用上新脚本。

## 编写约定

- 每个脚本都能单独运行，不依赖 `biobubble.sh`。
- 能调整的设置放在脚本开头，用环境变量覆盖，例如 `MAMBA_ROOT=~/mm biobubble micromamba`。
- 脚本要能反复运行：装过的跳过，已经写入的配置不重复写入。
- 输出统一用 `msg`、`warn` 和 `die` 三个函数，写法照 `scripts/micromamba.sh`。
- `biobubble.sh` 只用 bash 3.2 支持的写法，因为新 Mac 自带的 bash 是 3.2。
