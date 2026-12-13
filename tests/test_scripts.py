"""用临时 HOME 和受控的命令行工具测试脚本，不修改真实环境。"""

import json
import os
from pathlib import Path
import pty
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
BASH = shutil.which(os.environ.get("TEST_BASH", "bash"))
TOOLS = ("micromamba", "miniconda")
JUPYTER = ("jupyterlab", "jupyter-kernel")

# 记录变更请求。create 模拟建好环境，remove 可模拟工具返回成功但文件没删。
MANAGER = r'''
case "$1 $2" in
  "info --base") echo "$MC_ROOT";;
  "info --json") echo "$INFO";;
  "env list") echo "$ENV_LIST"; exit "$LIST_RC";;
  "shell deinit"|"init --reverse") exit 0;;
  *)
    echo "$*" >> "$HOME/actions"
    op=$1
    while [ "$#" -gt 0 ]; do
      case "$1" in -p) p=$2;; -n) p="$MAMBA_ROOT/envs/$2";; esac
      shift
    done
    case "$op" in
      create)
        mkdir -p "$p/bin" "$p/conda-meta"
        touch "$p/conda-meta/history"
        cp "$HOME/launcher" "$p/bin/jupyter-lab";;
      env)
        if [ "$REMOVE" = yes ]; then
          rm -f "$p/conda-meta/history" "$p/bin/jupyter-lab"
        fi;;
      remove)
        if [ "$REMOVE" = yes ]; then
          rm -f "$p/bin/jupyter-lab" "$p/conda-meta/jupyterlab-4-0.json"
        fi;;
    esac;;
esac
'''


def executable(path, body):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("#!/bin/bash\nset -e\n" + body + "\n")
    path.chmod(0o700)


class Scripts(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.tmp = Path(temp.name).resolve()
        self.home = self.tmp / "home"
        self.bin = self.home / ".local/bin"
        self.bin.mkdir(parents=True)
        (self.bin / "bash").symlink_to(BASH)
        self.mm = self.home / "micromamba"
        self.mc = self.home / "miniconda3"
        self.data = self.home / ".local/share/jupyter"
        self.envs = []
        self.actions = self.home / "actions"
        self.profile = self.home / ".bashrc"
        executable(self.home / "launcher", "echo 4.0")

    def call(self, *args, keys=None, script=None, **options):
        env = dict(HOME=self.home, SHELL=BASH, PATH=f"{self.bin}:/usr/bin:/bin:/usr/sbin:/sbin",
                   MAMBA_ROOT=self.mm, MC_ROOT=self.mc, JUPYTER_DATA_DIR=self.data,
                   CHANGE_SHELL="no", MAMBA_OFFLINE="true", CONDA_OFFLINE="true",
                   ENV_LIST=json.dumps({"envs": self.envs}, indent=2),
                   INFO=json.dumps({"envs directories": [str(self.mm / "envs")]}),
                   LIST_RC="0", REMOVE="yes", TMPDIR=self.tmp)
        env.update(options)
        if keys is not None:
            master, slave = pty.openpty()
            os.write(master, keys.encode() + b"\x04" * 5)
        try:
            return subprocess.run([BASH, script or ROOT / "biobubble.sh", *args],
                                  env=env, cwd=self.tmp, text=True, timeout=15,
                                  stdin=slave if keys is not None else subprocess.DEVNULL,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        finally:
            if keys is not None:
                os.close(master)
                os.close(slave)

    def ok(self, *args, **kwargs):
        result = self.call(*args, **kwargs)
        self.assertEqual(result.returncode, 0, result.stdout)
        return result.stdout

    def fails(self, *args, **kwargs):
        result = self.call(*args, **kwargs)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        return result.stdout

    def environment(self, path, lab=False):
        executable(self.bin / "micromamba", MANAGER)
        (path / "conda-meta").mkdir(parents=True)
        (path / "conda-meta/history").touch()
        self.envs.append(str(path))
        executable(path / "bin/python", 'if [ "$1" = -m ]; then echo "$0 $*" >> "$HOME/actions"; fi')
        executable(path / "bin/jupyter", r'''
case "$1" in
  --data-dir) echo "$JUPYTER_DATA_DIR";;
  --config-dir) echo "$JUPYTER_CONFIG_DIR";;
  kernelspec) echo "$*" >> "$HOME/actions";;
esac''')
        if lab:
            shutil.copy(self.home / "launcher", path / "bin/jupyter-lab")
            (path / "conda-meta/jupyterlab-4-0.json").write_text('{"name": "jupyterlab"}')
        return path

    def kernel(self, prefix, name="demo"):
        d = self.data / "kernels" / name
        d.mkdir(parents=True)
        (d / "kernel.json").write_text(json.dumps(
            {"argv": [str(prefix / "bin/python"), "-m", "ipykernel"], "display_name": name}, indent=2))
        return d

    def test_existing_target_alias(self):
        env = self.environment(self.mm / "envs/Jupyter", lab=True)
        target = env.parent / "jupyter"
        if not target.exists():  # 在区分大小写的卷上用软链接模拟同一目录。
            target.symlink_to(env)
        self.call("jupyterlab", keys="\n\n")
        self.assertFalse(self.actions.exists())
        self.assertTrue((env / "conda-meta/history").exists())

    def test_missing_or_broken_list_never_creates(self):
        self.environment(self.mm)
        for options in [{"LIST_RC": "1"}, {"ENV_LIST": "{}"}, {"ENV_LIST": '{"envs": ["/bad"'}]:
            with self.subTest(options=options):
                self.fails("jupyterlab", **options)
                self.assertFalse(self.actions.exists())

    def test_custom_envs_dir_and_missing_registration(self):
        self.environment(self.mm)
        d = self.home / "other envs"
        d.mkdir()
        info = json.dumps({"envs directories": [str(d)]})
        (d / "existing").mkdir()
        self.fails("jupyterlab", INFO=info, JUPYTER_ENV="existing")
        self.assertFalse(self.actions.exists())
        self.ok("jupyterlab", INFO=info, JUPYTER_ENV="new")
        self.assertTrue((d / "new/bin/jupyter-lab").exists())

    def test_duplicate_names_and_direct_paths(self):
        first = self.environment(self.mm / "envs/demo", lab=True)
        second = self.environment(self.mc / "envs/demo", lab=True)
        executable(self.mc / "bin/conda", MANAGER)
        for cmd, var in zip(JUPYTER, ("JUPYTER_ENV", "KERNEL_ENV")):
            self.assertIn("有 2 个环境", self.fails(cmd, **{var: "demo"}))
            self.assertIn(str(second), self.ok(cmd, keys="2\n\n\n"))
            self.assertIn(str(second), self.ok(cmd, **{var: str(second) + "/"}))
            self.assertIn(str(first), self.ok(cmd, **{var: "demo"}, CONDA_TOOL="micromamba"))
        self.assertIn(str(second / "bin/python"), self.actions.read_text())

    def test_compact_env_list(self):
        p = self.environment(self.mm / "envs/demo", lab=True)
        self.ok("jupyterlab", JUPYTER_ENV=str(p), ENV_LIST=json.dumps({"envs": self.envs}))
        self.assertFalse(self.actions.exists())

    def test_special_names(self):
        self.environment(self.mm / "envs/demo")
        for name in (".", ".."):
            self.fails("jupyter-kernel", KERNEL_ENV="demo", KERNEL_NAME=name)
            self.fails("jupyterlab", JUPYTER_ENV=name)
        self.assertFalse(self.actions.exists())

    def test_kernel_only_deletes_selected_directory(self):
        p = self.environment(self.mm / "envs/demo")
        selected = self.kernel(p)
        other = self.kernel(p, "second")
        self.ok("uninstall", "jupyter-kernel", keys="1\ny\nn\n")
        self.assertFalse(selected.exists())
        self.assertTrue(other.exists())
        self.assertFalse(self.actions.exists(), "不应按全局搜索顺序再删除同名内核")

    def test_base_and_shared_registry(self):
        for root in (self.mm, self.mc):
            self.environment(root, lab=True)
            self.kernel(root)
            for cmd in JUPYTER:
                opts = dict(MAMBA_ROOT=str(self.mm) + "/", CONDA_TOOL="micromamba")
                output = self.ok("uninstall", cmd, keys=("1\n" if cmd == "jupyter-kernel" else "") + "y\ny\n", **opts)
                self.assertNotIn("连环境", output)
                if self.actions.exists():
                    self.assertNotIn("env remove", self.actions.read_text())

    def test_custom_named_environment(self):
        directory = self.home / "中文"
        p = self.environment(directory / "demo", lab=True)
        executable(self.mc / "bin/conda", MANAGER)
        (self.mc / "bin/python").symlink_to(sys.executable)
        opts = dict(CONDA_TOOL="conda", INFO=json.dumps({"envs_dirs": [str(directory)]}))
        self.ok("uninstall", "jupyterlab", keys="y\ny\n", **opts)
        self.assertFalse((p / "conda-meta/history").exists())

    def test_unsuccessful_env_removal(self):
        self.environment(self.mm / "envs/demo", lab=True)
        self.fails("uninstall", "jupyterlab", keys="y\ny\n", REMOVE="no")
        self.ok("jupyterlab", "--status")

    def test_deleting_named_env_is_still_possible(self):
        self.environment(self.mm / "envs/named", lab=True)
        self.ok("uninstall", "jupyterlab", keys="y\ny\n")
        self.assertIn("env remove", self.actions.read_text())

    def test_config_never_deletes_home_or_shared_paths(self):
        for name in ("//", "/Documents"):
            with self.subTest(name=name):
                d = self.home / "Documents"
                d.mkdir(exist_ok=True)
                marker = d / "keep"
                marker.touch()
                self.environment(self.mm / "envs" / str(len(self.envs)), lab=True)
                self.ok("uninstall", "jupyterlab", keys="y\nn\ny\n", JUPYTER_CONFIG_DIR=str(self.home)+name)
                self.assertTrue(marker.exists())

    def test_normal_cleanup(self):
        self.environment(self.mm / "envs/demo", lab=True)
        self.data.mkdir(parents=True)
        self.ok("uninstall", "jupyterlab", keys="y\nn\ny\n")
        self.assertFalse(self.data.exists())

    def test_cannot_report_false_removal(self):
        p = self.environment(self.mm / "envs/demo", lab=True)
        self.data.mkdir(parents=True)
        for recorded in (True, False):
            if not recorded:
                (p / "conda-meta/jupyterlab-4-0.json").unlink()
            self.fails("uninstall", "jupyterlab", keys="y\nn\ny\n", REMOVE="no")
            self.assertTrue(self.data.exists())
            self.ok("jupyterlab", "--status")

    def test_unknown_root_is_not_installed(self):
        for name, root in zip(TOOLS, (self.mm, self.mc)):
            root.mkdir()
            (root / "keep").touch()
            self.fails(name, "--status")
            self.call("uninstall", name, keys="yes\nn\n")
            self.assertTrue((root / "keep").exists())

    def test_recognized_installations_and_cancel(self):
        for name, root in zip(TOOLS, (self.mm, self.mc)):
            (root / "conda-meta").mkdir(parents=True)
            (root / "conda-meta/history").touch()
            hook = "mamba.sh" if name == "micromamba" else "conda.sh"
            executable(root / "etc/profile.d" / hook, "true")
            self.ok(name, "--status")
            self.ok("uninstall", name, keys="no\n")
            self.assertTrue(root.is_dir())
            self.ok("uninstall", name, keys="yes\nn\n")
            self.assertFalse(root.exists())

    def test_ordinary_directory_with_existing_init(self):
        for name, root, tag in zip(TOOLS, (self.mm, self.mc), ("mamba", "conda")):
            root.mkdir()
            (root / "keep").touch()
            content = f"# >>> {tag} initialize >>>\nhook\n# <<< {tag} initialize <<<\n"
            self.profile.write_text(content)
            self.fails("uninstall", name, keys="yes\nn\n")
            self.assertTrue((root / "keep").is_file())
            self.assertEqual(self.profile.read_text(), content)

    def test_miniconda_never_recreates_an_existing_bash_env(self):
        # 模拟旧版系统 Bash，第二次部署时 bash 环境已经存在，但缺少 bash 程序。
        (self.bin / "bash").unlink()
        executable(self.bin / "bash", 'if [ "$1" = -c ]; then echo 3.2; else exec /bin/bash "$@"; fi')
        executable(self.mc / "bin/conda", 'if [ "$1" = create ]; then echo create > "$HOME/actions"; fi')
        existing = self.mc / "envs/bash"
        existing.mkdir(parents=True)
        (existing / "keep").touch()
        self.fails("miniconda")
        self.assertFalse(self.actions.exists())
        self.assertTrue((existing / "keep").exists())

    def test_home_alias_never_removed(self):
        (self.home / "conda-meta").mkdir()
        (self.home / "conda-meta/history").touch()
        for hook in ("mamba.sh", "conda.sh"):
            executable(self.home / "etc/profile.d" / hook, "true")
        aliases = [str(self.home) + "//"]
        case_alias = self.tmp / "Home"
        if case_alias.exists() and case_alias.samefile(self.home):
            aliases.append(str(case_alias))
        for name, var in zip(TOOLS, ("MAMBA_ROOT", "MC_ROOT")):
            for alias in aliases:
                marker = self.home / "keep"
                marker.touch()
                self.fails("uninstall", name, keys="yes\nn\n", **{var: alias})
                self.assertTrue(marker.exists())

    def test_home_inside_envs_directory(self):
        self.environment(self.home, lab=True)
        info = json.dumps({"envs directories": [str(self.tmp)]})
        output = self.ok("uninstall", "jupyterlab", keys="y\ny\n", INFO=info)
        self.assertNotIn("连环境", output)
        self.assertTrue((self.home / "conda-meta/history").exists())

    def test_missing_end_marker_preserves_bashrc(self):
        for name, tag in zip(TOOLS, ("mamba", "conda")):
            content = f"export BEFORE=yes\n# >>> {tag} initialize >>>\nexport KEEP=yes\n"
            self.profile.write_text(content)
            self.fails("uninstall", name, keys="yes\nn\n")
            self.assertEqual(self.profile.read_text(), content)

    def test_valid_block_preserves_user_settings(self):
        for name, tag in zip(TOOLS, ("mamba", "conda")):
            self.profile.write_text(f"before\n# >>> {tag} initialize >>>\nhook\n# <<< {tag} initialize <<<\nafter\n")
            self.ok("uninstall", name, keys="yes\nn\n")
            self.assertEqual(self.profile.read_text(), "before\nafter\n")

    def test_extra_arguments(self):
        self.environment(self.mm)
        for args in [("mirror", "tuna"), ("help", "micromamba"), ("uninstall", "jupyterlab")]:
            self.fails(*args, "--unknown", keys="n\n")
        for cmd in TOOLS + JUPYTER:
            output = self.fails(cmd, "--status", "--unknown")
            self.assertIn("参数", output)
        self.assertFalse((self.home / ".condarc").exists())

    def test_mirror_backup(self):
        config = self.home / ".condarc"
        config.write_text("old")
        self.ok("mirror", "tuna")
        self.ok("mirror", "official")
        self.assertEqual((self.home / ".condarc.bak").read_text(), "old")
        self.assertNotIn("custom_channels", config.read_text())

    @unittest.skipUnless(shutil.which("git"), "需要 git")
    def test_local_git_update(self):
        remote = self.tmp / "upstream"
        live = self.tmp / "clone"
        remote.mkdir()

        def git(at, *args):
            subprocess.run(["git", "-C", at, "-c", "user.name=Test", "-c", "user.email=test@example.org",
                            *args], env={"HOME": self.home, "PATH": "/usr/bin:/bin"}, check=True,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE)

        git(remote, "init")
        shutil.copy(ROOT / "biobubble.sh", remote)
        shutil.copytree(ROOT / "scripts", remote / "scripts")
        git(remote, "add", ".")
        git(remote, "commit", "-m", "original")
        git(remote, "clone", str(remote), str(live))
        script = live / "biobubble.sh"
        (remote / "scripts/bad.sh").write_text("if then\n")
        git(remote, "add", ".")
        git(remote, "commit", "-m", "broken")
        self.fails("update", script=script)
        self.assertFalse((live / "scripts/bad.sh").exists())
        (remote / "scripts/bad.sh").write_text("echo fixed\n")
        git(remote, "commit", "-am", "fixed")
        self.ok("update", script=script)
        self.assertEqual((live / "scripts/bad.sh").read_text(), "echo fixed\n")

    def test_update_validates_before_replacement(self):
        live = self.home / ".local/share/biobubble"
        live.mkdir(parents=True)
        entry = live / "biobubble.sh"
        shutil.copy(ROOT / entry.name, entry)
        shutil.copytree(ROOT / "scripts", live / "scripts")
        marker = live / "old"
        marker.touch()
        # 在 macOS 和 Linux 上都强制走压缩包路径。
        executable(self.bin / "uname", "echo Darwin")
        executable(self.bin / "xcode-select", "exit 1")
        archive = self.tmp / "release.tgz"
        bad = self.tmp / "bad.sh"
        bad.write_text("if then\n")
        for kind in ("missing", "broken", "valid"):
            with tarfile.open(archive, "w:gz") as tar:
                tar.add(ROOT / "README.md", arcname="release/README.md")
                if kind != "missing":
                    tar.add(entry, arcname="release/biobubble.sh")
                    tar.add(live / "scripts", arcname="release/scripts")
                if kind == "broken":
                    tar.add(bad, arcname="release/scripts/bad.sh")
            if kind == "valid":
                executable(self.bin / "mv", 'case "$1" in *.new.*) exit 1;; *) exec /bin/mv "$@";; esac')
                self.fails("update", script=entry, BB_TARBALL=archive.as_uri())
                self.assertTrue(marker.exists())
                (self.bin / "mv").unlink()
            check = self.ok if kind == "valid" else self.fails
            check("update", script=entry, BB_TARBALL=archive.as_uri())
            self.assertEqual(marker.exists(), kind != "valid")
            self.assertTrue(entry.is_file())


if __name__ == "__main__":
    unittest.main()
