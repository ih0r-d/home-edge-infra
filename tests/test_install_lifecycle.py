"""Isolated installer lifecycle tests with controlled host-command substitutes."""

from __future__ import annotations

import fcntl
import hashlib
import os
import pty
import re
import select
import signal
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class InstallerLifecycleTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory(prefix="hei-install-test-")
        self.root = Path(self.temp.name).resolve()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.native_just = self.bin / "native-just"
        shutil.copy2(shutil.which("just"), self.native_just)
        self.logs = self.root / "var/log/home-edge-infra"
        self.logs.mkdir(parents=True, mode=0o700)
        self.legacy_logs = self.root / "var/log/home-pi-infra"
        self.legacy_install = self.root / "opt/home-pi-infra"
        self.legacy_config = self.root / "etc/home-pi-infra"
        (self.root / "run/lock").mkdir(parents=True)
        self.releases = self.root / "opt/home-edge-infra/releases"
        self.releases.mkdir(parents=True)
        self.config_root = self.root / "etc/home-edge-infra"
        self.config_root.mkdir(parents=True)
        self.config = self.root / "host.yaml"
        self.config.write_text("system_hostname: fixture-pi\nstorage_device_uuid: fixture-uuid\n")
        self.data = self.root / "ssd/srv/apps/fixture/data.txt"
        self.data.parent.mkdir(parents=True)
        self.data.write_text("persistent application data\n")
        self.release_tree = self.root / "release-tree"
        self._make_release_tree("0.1.6")
        self.archive = self.root / "fixture-release.tar.gz"
        self.archive.write_bytes(b"isolated archive payload")
        self.digest = hashlib.sha256(self.archive.read_bytes()).hexdigest()
        self._install_shims()
        self.env = {
            **os.environ,
            "PATH": f"{self.bin}:{Path(sys.executable).parent}:/usr/bin:/bin",
            "FIXTURE_ROOT": str(self.root),
            "FIXTURE_BIN": str(self.bin),
            "FIXTURE_RELEASE_TREE": str(self.release_tree),
            "FIXTURE_ARCHIVE": str(self.archive),
            "FIXTURE_DIGEST": self.digest,
            "FIXTURE_LOG": str(self.root / "commands.log"),
            "CI": "1",
            "TERM": "dumb",
            "TMPDIR": str(self.root),
        }
        self.installer = self._prepare_installer((ROOT / "install.sh").read_text(), "install.sh")

    def tearDown(self) -> None:
        self.temp.cleanup()

    def _make_release_tree(self, version: str) -> None:
        if self.release_tree.exists():
            shutil.rmtree(self.release_tree)
        (self.release_tree / "scripts").mkdir(parents=True)
        (self.release_tree / "ansible/playbooks").mkdir(parents=True)
        (self.release_tree / "VERSION").write_text(version + "\n")
        for filename in ("pyproject.toml", "uv.lock"):
            metadata = (ROOT / filename).read_text().replace('version = "0.1.7"', f'version = "{version}"', 1)
            (self.release_tree / filename).write_text(metadata)
        shutil.copy(ROOT / "scripts/release.py", self.release_tree / "scripts/release.py")
        for name in ("scripts/hei.sh", "scripts/hei.bash", "scripts/_hei", "scripts/stage-progress.py",
                     "scripts/hei-activation.py",
                     "ansible/roles/base/tasks/just.yaml",
                     "config/defaults/system.yaml", "config/config.example.yaml"):
            destination = self.release_tree / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(ROOT / name, destination)
        helper = self.release_tree / "scripts/hei-activation.py"
        source = self._fake_host_paths(helper.read_text())
        for destination in ("/usr/share/bash-completion/completions/hei", "/usr/local/share/zsh/site-functions/_hei"):
            source = source.replace(destination, str(self.root / destination.lstrip("/")))
        helper.write_text(source.replace('PATH_ROOT = Path("/")', f'PATH_ROOT = Path("{self.root}")')
                          .replace('Path("/run/lock")', f'Path("{self.root / "run/lock"}")')
                          .replace("TRUST_UID = 0", f"TRUST_UID = {os.geteuid()}")
                          .replace("            os.replace(staged, pointer)",
                                   "            if os.environ.get('FIXTURE_FAIL_SWITCH'): sys.exit(39)\n"
                                   "            os.replace(staged, pointer)"))
        (self.release_tree / "scripts/hei-cli.sh").write_text(
            (ROOT / "scripts/hei-cli.sh").read_text().replace('"$EUID" -ne 0', '${FIXTURE_UID:-0} -ne 0'),
        )
        (self.release_tree / "scripts/project.sh").write_text(
            self._fake_host_paths((ROOT / "scripts/project.sh").read_text()),
        )
        stage_runner = ROOT / "scripts/run-stage.sh"
        (self.release_tree / "scripts/run-stage.sh").write_text(self._fake_host_paths(stage_runner.read_text()))
        (self.release_tree / "ansible/callback_plugins").mkdir()
        shutil.copy(ROOT / "ansible/callback_plugins/home_edge_infra_compact.py", self.release_tree / "ansible/callback_plugins")
        shutil.copy(ROOT / "justfile", self.release_tree)
        shutil.copytree(ROOT / "just", self.release_tree / "just")
        just_recipe = self.release_tree / "just/infrastructure.just"
        just_recipe.write_text(self._fake_host_paths(just_recipe.read_text()))
        (self.release_tree / "scripts/update.sh").write_text(
            self._fake_host_paths((ROOT / "scripts/update.sh").read_text()),
        )
        (self.release_tree / "install.sh").write_text(self._fake_host_paths((ROOT / "install.sh").read_text()))
        (self.release_tree / "scripts/run-stage.sh").chmod(0o755)
        (self.release_tree / "scripts/validate-config.py").write_text(
            "import pathlib,sys\nif '--host-config' in sys.argv: print('present')\n"
            "if '--resolve-host-config' in sys.argv:\n"
            " path=pathlib.Path(sys.argv[-1]); print(path if path.is_file() else 'absent')\n",
        )
        doctor = self.release_tree / "scripts/doctor.sh"
        doctor.write_text(self._fake_host_paths((ROOT / "scripts/doctor.sh").read_text())
                          .replace('[[ "$EUID" != 0 ]]', '[[ 0 != 0 ]]'))
        (self.release_tree / "ansible/playbooks/bootstrap.yaml").write_text("---\n- hosts: localhost\n")
        (self.release_tree / "ansible/playbooks/deploy.yaml").write_text("---\n- hosts: localhost\n")

    def _fake_host_paths(self, source: str, *, previous: bool = False) -> str:
        paths = [
            "/opt/home-pi-infra", "/etc/home-pi-infra", "/run/home-pi-infra",
            "/var/log/home-pi-infra", "/run/lock/home-pi-infra-install.lock",
            "/opt/home-edge-infra", "/etc/home-edge-infra", "/run/home-edge-infra",
            "/var/log/home-edge-infra", "/run/lock/home-edge-infra-install.lock",
        ]
        replacements = {}
        for original in paths:
            destination = self.root / original.lstrip("/")
            if previous and "home-pi-infra" in original:
                # The v0.1.4 compatibility test uses the isolated canonical layout.
                destination = self.root / original.lstrip("/").replace("home-pi-infra", "home-edge-infra")
            replacements[original] = str(destination)
        source = re.sub("|".join(map(re.escape, paths)), lambda match: replacements[match[0]], source)
        for path in ("/opt/$PROJECT_SLUG", "/etc/$PROJECT_SLUG", "/run/$PROJECT_SLUG",
                     "/run/lock/$PROJECT_SLUG-install.lock", "/var/log/$PROJECT_SLUG"):
            source = source.replace(path, str(self.root / path.lstrip("/")))
        source = source.replace('[[ "$EUID" -eq 0 ]] || fail "run the installer through sudo as root"', ":")
        source = source.replace('[[ "$EUID" -eq 0 ]] || fail "run through the Just recipe with sudo"', ":")
        inherited_lock = self.root / "run/lock/home-pi-infra-install.lock"
        source = source.replace(
            f'[[ "$EUID" == 0 && /proc/$$/fd/9 -ef {inherited_lock} \\',
            "python3 -c 'import os,sys; raise SystemExit(not os.path.samestat(os.fstat(9), os.stat(sys.argv[1])))'"
            f' "{inherited_lock}" && [[ -n "$project_root" \\',
        )
        source = source.replace('"/etc/os-release"', f'"{self.root / "os-release"}"')
        source = source.replace('"/etc/rpi-issue"', f'"{self.root / "rpi-issue"}"')
        source = source.replace(". /etc/os-release", f'. "{self.root / "os-release"}"')
        source = source.replace("-r /etc/os-release", f'-r "{self.root / "os-release"}"')
        source = source.replace('export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"',
                                f'export PATH="{self.bin}:{Path(sys.executable).parent}:/usr/bin:/bin"')
        source = source.replace('export PATH="/usr/sbin:/usr/bin:/sbin:/bin:/usr/local/sbin:/usr/local/bin"',
                                f'export PATH="{self.bin}:{Path(sys.executable).parent}:/usr/bin:/bin"')
        source = source.replace('    export -n "${inherited_setting:?}"',
                                '    [[ "$inherited_setting" == FIXTURE_* || "$inherited_setting" == TMPDIR '
                                '|| "$inherited_setting" == CI ]] || export -n "${inherited_setting:?}"')
        source = source.replace('unset BASH_ENV ENV CDPATH GLOBIGNORE TMPDIR', 'unset BASH_ENV ENV CDPATH GLOBIGNORE')
        source = source.replace('[[ "$path" != / ]]', f'[[ "$path" != "{self.root}" ]]')
        source = source.replace("/usr/bin/python3 -I", f'"{sys.executable}" -I')
        for tool in ("dpkg", "uname", "flock", "uv"):
            directory = "/usr/local/bin" if tool == "uv" else "/usr/bin"
            source = source.replace(f"{directory}/{tool}", str(self.bin / tool))
        source = source.replace("UV_INSTALL_DIR=/usr/local/bin", f'UV_INSTALL_DIR="{self.bin}"')
        source = source.replace("/usr/lib/cargo/bin/coreutils/uname", str(self.bin / "rust-uname"))
        if "trusted_installer_path()" in source:
            source = source.replace("/usr/bin/stat", str(self.bin / "stat"))
        source = source.replace("/usr/local/bin/just", str(self.bin / "just"))
        source = source.replace("/usr/local/libexec/home-pi-infra/just-native",
                                str(self.root / "usr/local/libexec/home-pi-infra/just-native"))
        source = source.replace('"/tmp/$PROJECT_SLUG-stage.', '"$TMPDIR/$PROJECT_SLUG-stage.')
        source = source.replace("/usr/local/bin/hei", str(self.bin / "hei"))
        source = source.replace('"/usr/local/bin/.hei-restore.XXXXXX"', f'"{self.bin / ".hei-restore.XXXXXX"}"')
        if sys.platform != "linux":
            source = source.replace('[[ /proc/$$/fd/9 -ef "$lock_path" ]]',
                                    "python3 -c 'import os,sys; raise SystemExit(not os.path.samestat(os.fstat(9), os.stat(sys.argv[1])))' \"$lock_path\"")
        source = source.replace("ensure_root_directory /opt", f'ensure_root_directory "{self.root / "opt"}"')
        source = source.replace("ensure_root_directory /etc", f'ensure_root_directory "{self.root / "etc"}"')
        source = source.replace("in /opt /etc ", f'in "{self.root / "opt"}" "{self.root / "etc"}" ')
        return source

    def _launcher_source(self, source: str) -> str:
        source = source.replace("/usr/local/bin/just", str(self.native_just))
        source = source.replace('TRUST_ROOT="/"', f'TRUST_ROOT="{self.root}"')
        source = source.replace("TRUST_UID=0", f"TRUST_UID={os.geteuid()}")
        if sys.platform != "linux":
            source = source.replace('if [[ "$EUID" -ne 0 ]]; then',
                                    'if [[ ${FIXTURE_UID:-0} -ne 0 ]]; then')
        source = source.replace('    exec /usr/bin/env -i', '''    local -a fixture_env=()
    local variable
    for variable in "${!FIXTURE_@}"; do fixture_env+=("$variable=${!variable}"); done
    exec /usr/bin/env -i "${fixture_env[@]}" "TMPDIR=$TMPDIR" "CI=$CI" "XDG_STATE_HOME=${XDG_STATE_HOME:-$TMPDIR}"''')
        return self._fake_host_paths(source)

    def _prepare_installer(self, source: str, name: str, *, previous: bool = False) -> Path:
        path = self.root / name
        path.write_text(self._fake_host_paths(source, previous=previous))
        path.chmod(0o755)
        return path

    def _script(self, name: str, body: str) -> None:
        path = self.bin / name
        path.write_text("#!/usr/bin/env python3\n" + body)
        path.chmod(0o755)

    def _install_shims(self) -> None:
        (self.root / "os-release").write_text('ID=ubuntu\nVERSION_ID="24.04"\n')
        sudo = self.bin / "sudo"
        sudo.write_text('#!/bin/sh\nexec "$@"\n')
        sudo.chmod(0o755)
        self._script("dpkg", "import sys\nprint('arm64')\n")
        self._script("uname", "import sys\nprint('Linux' if '-s' in sys.argv else 'aarch64')\n")
        self._script(
            "flock",
            "import fcntl,sys\n"
            "try: fcntl.flock(int(sys.argv[-1]), fcntl.LOCK_EX|fcntl.LOCK_NB)\n"
            "except BlockingIOError: raise SystemExit(1)\n",
        )
        self._script(
            "dpkg-query",
            "import os\n"
            "if not os.environ.get('FIXTURE_BASE_TOOLS_INSTALLED'): raise SystemExit(1)\n"
            "print('install ok installed')\n",
        )
        self._script(
            "apt-get",
            "import os,sys\n"
            "with open(os.environ['FIXTURE_LOG'],'a') as f: f.write('apt-get '+' '.join(sys.argv[1:])+'\\n')\n"
            "print('apt-get '+' '.join(sys.argv[1:]), flush=True)\n"
            "if os.environ.get('FIXTURE_WARNING'): print('WARNING: fixture package warning',flush=True)\n"
            "mode=os.environ.get('FIXTURE_APT_MODE','')\n"
            "if mode and sys.argv[1] == 'update':\n"
            " attempts=sum('apt-get update' in line for line in open(os.environ['FIXTURE_LOG']))\n"
            " if mode == 'permanent': print('E: Repository is not signed'); raise SystemExit(100)\n"
            " mixed={'mixed_checksum':'E: Hash Sum mismatch', 'mixed_signature':'E: BADSIG fixture',\n"
            "        'mixed_tls':'E: Certificate verification failed', 'mixed_unknown':'E: Unknown permanent failure',\n"
            "        'mixed_dpkg':'E: Sub-process /usr/bin/dpkg returned an error code (1)'}\n"
            " if mode in mixed: print('Err:1 fixture repository\\n  Could not resolve mirror.invalid\\n'+mixed[mode]); raise SystemExit(100)\n"
            " if mode == 'unknown': print('E: Unknown failure'); raise SystemExit(100)\n"
            " if mode == 'network': print('Err:1 fixture repository\\n  Could not resolve mirror.invalid'); raise SystemExit(100)\n"
            " if mode == 'other_status': print('E: Could not resolve mirror.invalid'); raise SystemExit(35)\n"
            " if mode == 'exhausted' or attempts == 1:\n"
            "  print('E: File has unexpected size. Mirror sync in progress'); raise SystemExit(100)\n"
            "raise SystemExit(int(os.environ.get('FIXTURE_FAIL_APT','0')))\n",
        )
        self._script(
            "uv",
            "import os,sys,time,shutil,pathlib,subprocess\n"
            "args=sys.argv[1:]\n"
            "if args == ['--version']: print('uv 0.11.6'); raise SystemExit(0)\n"
            "with open(os.environ['FIXTURE_LOG'],'a') as f: f.write('uv '+' '.join(args)+'\\n')\n"
            "if '--disabled-optional' in args: raise SystemExit(0)\n"
            "if 'ansible-playbook' in args:\n"
            " playbook=args[args.index('ansible-playbook')+1]\n"
            " if os.environ.get('FIXTURE_DELAY_STAGE') == playbook: print('[WARN] Fixture stage ready', flush=True); time.sleep(90)\n"
            " key='FIXTURE_FAIL_BOOTSTRAP' if 'bootstrap.yaml' in playbook else 'FIXTURE_FAIL_READINESS'\n"
            " tags=args[args.index('--tags')+1] if '--tags' in args else ''\n"
            " project=args[args.index('--project')+1] if '--project' in args else str(pathlib.Path.cwd().parent)\n"
            " if os.environ.get('FIXTURE_JUST_ROLE') and 'bootstrap.yaml' in playbook:\n"
            "  candidate=pathlib.Path(project)/'ansible/playbooks/fixture-just.yaml'\n"
            "  if candidate.is_file() and (tags=='just' or 'hei-activate' in tags or 'hei-cli-activate' in tags\n"
            "       or (not tags and '--skip-tags' not in args\n"
            "       and not os.environ.get('HOME_EDGE_INFRA_DEFER_LAUNCHER'))):\n"
            "   role=[os.environ['FIXTURE_JUST_ROLE'], '-i', 'localhost,', str(candidate)]\n"
            "   if tags: role += ['--tags',tags]\n"
            "   environment={**os.environ, 'PATH':'/usr/sbin:/usr/bin:/sbin:/bin'}\n"
            "   code=subprocess.run(role, env=environment, timeout=30).returncode\n"
            "   if code: raise SystemExit(code)\n"
            "   if tags=='just' and os.environ.get('FIXTURE_FAIL_HISTORICAL_ACTIVATION'): raise SystemExit(38)\n"
            " if (os.environ.get('FIXTURE_ANSIBLE') and 'bootstrap.yaml' in playbook and not tags\n"
            "     and (pathlib.Path(project)/'ansible/playbooks/fixture-firewall.yaml').is_file()):\n"
            "  extra=[args[index+1] for index,arg in enumerate(args) if arg=='--extra-vars']\n"
            "  code=subprocess.run([str(pathlib.Path(os.environ['FIXTURE_BIN'])/'fixture-firewall'),project,tags,*extra]).returncode\n"
            "  if code: raise SystemExit(code)\n"
            " if (os.environ.get('FIXTURE_MANAGE_HEI') and 'bootstrap.yaml' in playbook\n"
            "     and not os.environ.get('HOME_EDGE_INFRA_DEFER_LAUNCHER') and '--skip-tags' not in args):\n"
            "  release=pathlib.Path(project)\n"
            "  if 'hei-cli-activate' in tags:\n"
            "   root=pathlib.Path(os.environ['FIXTURE_ROOT'])\n"
            "   for path, asset in (('usr/share/bash-completion/completions/hei','hei.bash'),\n"
            "                       ('usr/local/share/zsh/site-functions/_hei','_hei')):\n"
            "    target=root/path; target.parent.mkdir(parents=True,exist_ok=True); shutil.copy2(release/'scripts'/asset,target)\n"
            "   if os.environ.get('FIXTURE_FAIL_LAUNCHER'): raise SystemExit(37)\n"
            "  shutil.copy2(release/'scripts/hei.sh', pathlib.Path(os.environ['FIXTURE_BIN'])/'hei')\n"
            "  if 'hei-cli-activate' in tags:\n"
            "   if os.environ.get('FIXTURE_FAIL_ACTIVATION'): raise SystemExit(38)\n"
            "   if os.environ.get('FIXTURE_INTERRUPT_ACTIVATION'): print('[WARN] Activation synchronized', flush=True); time.sleep(90)\n"
            " if os.environ.get('FIXTURE_UNCHANGED'):\n"
            "  print('Changed: 0 | Warnings: 0 | Failed: 0', flush=True)\n"
            " else:\n"
            "  print('[CHANGED] fixture-pi', flush=True); print('Changed: 1 | Warnings: 0 | Failed: 0', flush=True)\n"
            " raise SystemExit(int(os.environ.get(key,'0')))\n"
            "raise SystemExit(0)\n",
        )
        self._script(
            "just",
            "import os,sys\n"
            "if sys.argv[1:] == ['--version']: print('just 1.59.0'); raise SystemExit(0)\n"
            "with open(os.environ['FIXTURE_LOG'],'a') as f: f.write('just '+' '.join(sys.argv[1:])+'\\n')\n"
            "raise SystemExit(int(os.environ.get('FIXTURE_FAIL_DEPENDENCIES','0')))\n",
        )
        self._script(
            "curl",
            "import os,shutil,sys\n"
            "args=sys.argv[1:]\n"
            "url=next((x for x in args if x.startswith('http')), '')\n"
            "with open(os.environ['FIXTURE_LOG'],'a') as f: f.write('curl '+url+'\\n')\n"
            "if url.startswith('https://astral.sh/uv/'):\n"
            " print('[ \"$UV_INSTALL_DIR\" = \"$FIXTURE_BIN\" ] || exit 99')\n"
            " print('cp \"$FIXTURE_BIN/uv-pinned\" \"$UV_INSTALL_DIR/uv\"')\n"
            " raise SystemExit(0)\n"
            "if url == 'https://just.systems/install.sh':\n"
            " print('echo \"install-just $*\" >> \"$FIXTURE_LOG\"')\n"
            " print('cp \"$FIXTURE_BIN/just-pinned\" \"$FIXTURE_BIN/just\"')\n"
            " raise SystemExit(0)\n"
            "if '--output' in args:\n"
            " target=args[args.index('--output')+1]\n"
            " if 'SHA256SUMS' in url:\n"
            "  digest='0'*64 if os.environ.get('FIXTURE_BAD_SUM') else os.environ['FIXTURE_DIGEST']\n"
            "  prefix='home-edge-infra' if url.endswith('.edge') or os.environ.get('FIXTURE_TARGET_VERSION','0.1.6') not in ('0.1.5','0.1.6') else 'home-pi-infra'\n  open(target,'w').write(digest+'  '+prefix+'-'+os.environ.get('FIXTURE_TARGET_VERSION','0.1.6')+'.tar.gz\\n')\n"
            " else: shutil.copyfile(os.environ['FIXTURE_ARCHIVE'],target)\n"
            "else: sys.stdout.write('exit 0\\n')\n",
        )
        self._script(
            "sha256sum",
            "import hashlib,os,sys\n"
            "manifest=sys.argv[-1]\n"
            "entry=open(manifest).read().split()\n"
            "path=os.path.join(os.path.dirname(manifest),entry[-1])\n"
            "actual=hashlib.sha256(open(path,'rb').read()).hexdigest()\n"
            "if actual != entry[0]: print(path+': FAILED'); raise SystemExit(1)\n"
            "print(path+': OK')\n",
        )
        self._script(
            "tar",
            "import os,shutil,sys\n"
            "args=sys.argv[1:]\n"
            "tree=os.environ['FIXTURE_RELEASE_TREE']\n"
            "version=os.environ.get('FIXTURE_TARGET_VERSION','0.1.6')\n"
            "root=('home-pi-infra-' if version in ('0.1.5','0.1.6') else 'home-edge-infra-')+version\n"
            "paths=[root+'/']+[root+'/'+str(p.relative_to(tree)) for p in sorted(__import__('pathlib').Path(tree).rglob('*'))]\n"
            "if '-tzf' in args: print('\\n'.join(paths)); raise SystemExit(0)\n"
            "if '-tvzf' in args:\n"
            " for p in paths: print(('drwxr-xr-x' if p.endswith('/') else '-rw-r--r--')+' user/group 0 2026-01-01 00:00 '+p)\n"
            " raise SystemExit(0)\n"
            "if '-xzf' in args:\n"
            " dest=args[args.index('-C')+1]\n"
            " shutil.copytree(tree,dest,dirs_exist_ok=True); raise SystemExit(0)\n"
            "raise SystemExit(2)\n",
        )
        self._script(
            "stat",
            "import os,stat,sys\n"
            "fmt=sys.argv[sys.argv.index('-c')+1]; path=sys.argv[-1]\n"
            "st=os.stat(path,follow_symlinks=False)\n"
            "mode=format(stat.S_IMODE(st.st_mode),'o')\n"
            "print({'%u':'0', '%u %a':'0 '+mode}.get(fmt,mode))\n",
        )
        self._script(
            "install",
            "import os,shutil,sys\n"
            "args=sys.argv[1:]; directory='-d' in args; mode=None; paths=[]; i=0\n"
            "while i<len(args):\n"
            " x=args[i]\n"
            " if x in ('-o','-g','-m'): \n"
            "  if x=='-m': mode=args[i+1]\n"
            "  i+=2; continue\n"
            " if x=='-d': i+=1; continue\n"
            " if x=='--': i+=1; continue\n"
            " paths.append(x); i+=1\n"
            "if directory:\n"
            " for p in paths: os.makedirs(p,exist_ok=True); os.chmod(p,int(mode or '755',8))\n"
            "else:\n"
            " src,dst=paths[-2:]; os.makedirs(os.path.dirname(dst),exist_ok=True)\n"
            " if src=='/dev/null': open(dst,'ab').close()\n"
            " else: shutil.copyfile(src,dst)\n"
            " os.chmod(dst,int(mode or '644',8))\n",
        )
        self._script(
            "ln",
            "import os,sys\n"
            "args=[x for x in sys.argv[1:] if x not in ('-s','-sT','-T','--')]\n"
            "link=os.symlink if '-s' in sys.argv or '-sT' in sys.argv else os.link\n"
            "link(args[-2],args[-1])\n",
        )
        self._script(
            "mv",
            "import os,sys\n"
            "args=[x for x in sys.argv[1:] if x not in ('-T','-f','--')]\n"
            "if os.environ.get('FIXTURE_FAIL_SWITCH') and os.path.basename(args[-2]).startswith('.current-'): raise SystemExit(39)\n"
            "os.replace(args[-2],args[-1])\n",
        )
        self._script(
            "chmod",
            "import os,sys\n"
            "args=[x for x in sys.argv[1:] if x!='--']; mode=int(args[0],8)\n"
            "for path in args[1:]: os.chmod(path,mode)\n",
        )

    def _run(self, script: Path, *args: str, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["bash", str(script), *args],
            env={**self.env, **(env or {})},
            text=True,
            capture_output=True,
            timeout=30,
            check=False,
        )

    def _seed_active_release(self, version: str = "0.1.4") -> Path:
        release = self.releases / version
        release.mkdir(parents=True, exist_ok=True)
        (release / "VERSION").write_text(version + "\n")
        (release / ".release.sha256").write_text("a" * 64 + "\n")
        (release / "scripts").mkdir(exist_ok=True)
        (release / "ansible").mkdir(exist_ok=True)
        self._make_release_tree(version)
        shutil.copytree(self.release_tree, release, dirs_exist_ok=True)
        (release / "VERSION").write_text(version + "\n")
        (release / ".release.sha256").write_text("a" * 64 + "\n")
        active = self.root / "opt/home-edge-infra/current"
        active.parent.mkdir(parents=True, exist_ok=True)
        active.symlink_to(release)
        self._make_release_tree("0.1.6")
        return release

    def _assert_pointer(self, version: str) -> None:
        self.assertEqual((self.root / "opt/home-edge-infra/current").resolve().name, version)

    def test_fresh_install_preserves_data_and_creates_protected_log(self) -> None:
        result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config))
        self.assertEqual(result.returncode, 0, result.stderr)
        self._assert_pointer("0.1.6")
        self.assertEqual(self.data.read_text(), "persistent application data\n")
        installed_config = self.config_root / "config.yaml"
        self.assertEqual(installed_config.read_text(), self.config.read_text())
        log = next(self.logs.glob("install-*.log"))
        self.assertEqual(log.stat().st_mode & 0o777, 0o600)
        self.assertIn("[OK] Bootstrap", result.stdout)
        self.assertIn("[OK] Readiness", result.stdout)
        self.assertIn("[OK] Activation", result.stdout)
        self.assertEqual(result.stdout.count("Log: "), 1)
        self.assertEqual(result.stdout.count("[OK] Install v0.1.6 completed"), 1)

    def _platform_fixture(self, os_id, version, codename, package_arch, kernel_arch, pi_stage=None):
        (self.root / "os-release").write_text(
            f'ID={os_id}\nVERSION_ID="{version}"\nVERSION_CODENAME=\'{codename}\'\n',
        )
        pi_issue = self.root / "rpi-issue"
        if pi_stage is None:
            pi_issue.unlink(missing_ok=True)
        else:
            pi_issue.write_text(
                "Raspberry Pi reference 2026-04-21\n"
                f"Generated using pi-gen, https://github.com/RPi-Distro/pi-gen, {'a' * 40}, {pi_stage}\n",
            )
        self._script("dpkg", f"print({package_arch!r})\n")
        (self.bin / "uname").unlink(missing_ok=True)
        self._script("uname", f"import sys\nprint('Linux' if '-s' in sys.argv else {kernel_arch!r})\n")
        if os_id == "ubuntu" and version == "26.04":
            (self.bin / "uname").rename(self.bin / "rust-uname")
            (self.bin / "uname").symlink_to(self.bin / "rust-uname")

    def _run_platform_check(self, function):
        return subprocess.run(
            ["/bin/bash", "-p", "-ec", 'source "$1"; "$2"', "fixture", str(self.installer), function],
            env=self.env, text=True, capture_output=True, timeout=30,
        )

    def _assert_no_platform_mutation(self):
        self.assertFalse(any((self.root / "run/lock").iterdir()))
        self.assertFalse(any(self.logs.iterdir()))
        self.assertFalse(any(self.releases.iterdir()))
        self.assertFalse(any(self.config_root.iterdir()))
        self.assertFalse((self.releases.parent / "current").is_symlink())
        self.assertFalse(Path(self.env["FIXTURE_LOG"]).exists())

    def _assert_platform_rejected(self, message):
        result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config))
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(message, result.stderr)
        self._assert_no_platform_mutation()

    def test_detects_every_target_and_gates_provisioning_separately(self):
        for os_id, version, codename, pi_stage in (
            ("ubuntu", "24.04", "noble", None),
            ("ubuntu", "26.04", "resolute", None),
            ("debian", "13", "trixie", None),
            ("debian", "13", "trixie", "stage2"),
        ):
            for package, kernel in (("arm64", "aarch64"), ("amd64", "x86_64")):
                with self.subTest(os_id=os_id, version=version, stage=pi_stage, arch=package):
                    self._platform_fixture(os_id, version, codename, package, kernel, pi_stage)
                    platform = f"{'raspberry-pi-os' if pi_stage else os_id} {version} {package}"
                    if platform == "raspberry-pi-os 13 amd64":
                        self._assert_platform_rejected(f"Unsupported platform: {platform}")
                        continue
                    observed = self._run_platform_check("detect_platform")
                    self.assertEqual(observed.returncode, 0, observed.stderr)
                    self.assertEqual(observed.stdout.strip(), platform)
                    if platform == "ubuntu 24.04 arm64":
                        baseline = self._run_platform_check("require_provisioning_platform")
                        self.assertEqual(baseline.returncode, 0, baseline.stderr)
                    else:
                        self._assert_platform_rejected(f"Detected target platform {platform}. Provisioning")

    def test_excluded_releases_editions_and_architectures_fail_before_mutation(self):
        for os_id, version, codename, pi_stage, message in (
            ("debian", "12", "bookworm", None, "Unsupported operating system: debian 12"),
            ("debian", "12", "bookworm", "stage2", "Unsupported operating system: raspberry-pi-os 12"),
            ("debian", "13", "trixie", "stage4", "raspberry-pi-os 13 (stage4)"),
            ("debian", "13", "trixie", "stage5", "raspberry-pi-os 13 (stage5)"),
            ("ubuntu", "22.04", "jammy", None, "Unsupported operating system: ubuntu 22.04"),
            ("linuxmint", "22", "wilma", None, "Unsupported operating system: linuxmint 22"),
        ):
            for package, kernel in (("arm64", "aarch64"), ("amd64", "x86_64")):
                with self.subTest(os_id=os_id, version=version, stage=pi_stage, arch=package):
                    self._platform_fixture(os_id, version, codename, package, kernel, pi_stage)
                    self._assert_platform_rejected(message)
        for package, kernel, stage in (
            ("armhf", "aarch64", "stage2"), ("armhf", "armv7l", None),
            ("i386", "i686", None), ("riscv64", "riscv64", None),
            ("arm64", "x86_64", None), ("amd64", "aarch64", None),
        ):
            with self.subTest(package=package, kernel=kernel):
                self._platform_fixture("debian", "13", "trixie", package, kernel, stage)
                self._assert_platform_rejected(f"packages={package}, kernel={kernel}")

    def test_ambiguous_platform_metadata_is_rejected_and_never_executed(self):
        release = self.root / "os-release"
        marker = self.root / "executed-os-release"
        for metadata, message in (
            ('ID=ubuntu\nID=debian\nVERSION_ID="24.04"\n', "Ambiguous /etc/os-release identity"),
            ('ID=ubuntu\n', "Missing ID or VERSION_ID"),
            ('ID=ubuntu\nVERSION_ID="24.04"\nVERSION_CODENAME=trixie\n', "Cannot reconcile the release codename"),
            (f'ID=$(touch "{marker}")\nVERSION_ID=24.04\n', "Invalid /etc/os-release identity"),
        ):
            with self.subTest(metadata=metadata):
                release.write_text(metadata)
                self._assert_platform_rejected(message)
                self.assertFalse(marker.exists())
        release.unlink()
        self._assert_platform_rejected("Cannot read /etc/os-release")
        self._platform_fixture("debian", "13", "trixie", "arm64", "aarch64", "stage2")
        (self.root / "rpi-issue").write_text("Raspberry Pi reference\n")
        self._assert_platform_rejected("Unrecognized Raspberry Pi OS build metadata")
        self._platform_fixture("ubuntu", "24.04", "noble", "arm64", "aarch64", "stage2")
        self._assert_platform_rejected("Cannot reconcile Raspberry Pi OS metadata")

    def test_rejected_platform_does_not_create_runner_logs_or_lifecycle_lock(self):
        self._platform_fixture("debian", "13", "trixie", "arm64", "aarch64")
        runner = self.release_tree / "scripts/run-stage.sh"
        for operation in ("bootstrap", "deploy", "apply-cockpit"):
            with self.subTest(operation=operation):
                flags = ["--lifecycle"] if operation == "apply-cockpit" else []
                result = self._run(
                    runner, operation, "false", str(self.release_tree / "ansible"),
                    "--plan", "Bootstrap", *flags, "--run", "Bootstrap", "--", "false",
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Detected target platform debian 13 arm64. Provisioning", result.stderr)
                self._assert_no_platform_mutation()

    def test_standalone_installer_ignores_path_and_rejects_unsafe_tools_before_running_them(self) -> None:
        marker = self.root / "unexpected-command"
        untrusted = self.root / "untrusted"
        untrusted.mkdir()
        for name in ("dpkg", "uname", "flock"):
            tool = untrusted / name
            tool.write_text(f"#!/bin/sh\ntouch '{marker}'\nexit 99\n")
            tool.chmod(0o755)
        arguments = ("--version", "0.1.6", "--config", str(self.config))
        baseline = subprocess.check_output(["git", "show", "v0.1.6:install.sh"], cwd=ROOT, text=True)
        historical = self._prepare_installer(baseline, "historical-trust.sh")
        inherited_path = f"{untrusted}:{self.env['PATH']}"
        previous = self._run(historical, *arguments, env={"PATH": inherited_path})
        self.assertNotEqual(previous.returncode, 0, previous.stdout + previous.stderr)
        self.assertTrue(marker.exists())
        marker.unlink()
        clean = subprocess.run(["/bin/bash", "-p", str(self.installer), *arguments],
                               capture_output=True, text=True, timeout=30,
                               env={**self.env, "PATH": inherited_path, "BASH_ENV": str(untrusted / "dpkg")})
        self.assertEqual(clean.returncode, 0, clean.stdout + clean.stderr)
        self.assertFalse(marker.exists())
        for name in ("dpkg", "uname", "flock", "just", "uv"):
            with self.subTest(tool=name):
                tool = self.bin / name
                original = tool.read_bytes()
                tool.write_text(f"#!/bin/sh\ntouch '{marker}'\nexit 99\n")
                tool.chmod(0o775)
                try:
                    rejected = self._run(self.installer, *arguments)
                    self.assertEqual(rejected.returncode, 1, rejected.stdout + rejected.stderr)
                    self.assertIn(f"unsafe installer executable: {tool}", rejected.stderr)
                    self.assertFalse(marker.exists())
                finally:
                    tool.write_bytes(original)
                    tool.chmod(0o755)
        self.bin.chmod(0o775)
        rejected = self._run(self.installer, *arguments)
        self.assertEqual(rejected.returncode, 1, rejected.stdout + rejected.stderr)
        self.assertIn(f"unsafe installer executable: {self.bin / 'dpkg'}", rejected.stderr)

    def test_activation_recovery_survives_repeated_interruptions_and_commit(self) -> None:
        old = self._seed_active_release("0.1.6")
        self._make_release_tree("0.1.7")
        target = self.releases / "0.1.7"
        shutil.copytree(self.release_tree, target)
        helper = target / "scripts/hei-activation.py"
        code = helper.read_text().replace(
            "\ndef prepare(root, target):",
            "\ndef checkpoint(point):\n"
            "    if os.environ.get('FIXTURE_ACTIVATION_FAULT') == point:\n"
            "        os.kill(os.getpid(), 9)\n\n"
            "\ndef prepare(root, target):",
        )
        for line, point, after in (
            ("    os.rename(staging, record)", "preparing", False),
            ("    os.replace(temporary, path)", "before-restore", False),
            ("    os.replace(temporary, path)", "after-restore", True),
            ("            os.replace(staged, pointer)", "before-commit", False),
            ("            os.replace(staged, pointer)", "after-commit", True),
            ("    os.rename(record, finished)", "cleanup", True),
        ):
            indent = line[:len(line) - len(line.lstrip())]
            hook = f"{indent}checkpoint({point!r})"
            code = code.replace(line, f"{line}\n{hook}" if after else f"{hook}\n{line}")
        helper.write_text(code)
        root = self.releases.parent
        record = root / ".hei-activation"
        lock_path = self.root / "run/lock/home-edge-infra-install.lock"
        lock_path.touch()
        installed = self.bin / "hei"
        bash_completion = self.root / "usr/share/bash-completion/completions/hei"
        zsh_completion = self.root / "usr/local/share/zsh/site-functions/_hei"
        bash_completion.parent.mkdir(parents=True)
        zsh_completion.parent.mkdir(parents=True)
        original = "# Managed by Home Edge Infra\nprevious\n"
        new = "# Managed by Home Edge Infra\ncandidate\n"
        installed.write_text(original)
        installed.chmod(0o750)
        bash_completion.write_text(original)
        native = self.bin / "just"
        native_before = native.read_bytes()
        original_gid = native.stat().st_gid
        group = next((gid for gid in os.getgroups() if gid != original_gid), original_gid)
        if os.geteuid() == 0:
            group = 1 if original_gid != 1 else 2
        os.chown(native, -1, group)
        native.chmod(0o750)

        def invoke(operation, fault=None):
            arguments = [operation, str(root)]
            if operation == "prepare":
                arguments.append(str(target))
            return subprocess.run(
                ["/bin/bash", "-c", 'exec 9<"$1"; shift; flock -n 9 && exec "$@"', "_",
                 str(lock_path), sys.executable, "-I", str(helper), *arguments],
                env={**self.env, "FIXTURE_ACTIVATION_FAULT": fault or ""},
                capture_output=True, text=True, timeout=10,
            )

        def assert_status(result, expected=0):
            self.assertEqual(result.returncode, expected, result.stdout + result.stderr)

        def write_interface():
            for path in (installed, bash_completion, zsh_completion):
                path.write_text(new)
                path.chmod(0o755)
            native.write_text("new Just content")
            os.chown(native, -1, original_gid)
            native.chmod(0o755)

        assert_status(invoke("prepare", "preparing"), -signal.SIGKILL)
        self.assertFalse(record.exists())
        self.assertTrue((root / ".hei-activation.preparing").exists())
        self.assertEqual(installed.read_text(), original)
        assert_status(invoke("prepare"))
        manifest = (record / "manifest").read_bytes()
        assert_status(invoke("prepare"), 1)
        self.assertEqual((record / "manifest").read_bytes(), manifest)
        backup = record / "0"
        original_backup = backup.read_bytes()
        backup.write_bytes(b"damaged")
        rejected = self._run(target / "install.sh", "--recover")
        assert_status(rejected, 1)
        self.assertIn("Interface snapshot checksum mismatch", rejected.stderr)
        self.assertEqual((record / "manifest").read_bytes(), manifest)
        self.assertEqual(installed.read_text(), original)
        backup.write_bytes(original_backup)
        write_interface()
        assert_status(invoke("commit", "before-commit"), -signal.SIGKILL)
        self.assertEqual((root / "current").resolve(), old)
        for fault in ("before-restore", "after-restore"):
            result = self._run(target / "install.sh", "--recover", env={"FIXTURE_ACTIVATION_FAULT": fault})
            assert_status(result, 1)
            self.assertIn("activation recovery failed", result.stderr)
            self.assertEqual((record / "manifest").read_bytes(), manifest)
        with lock_path.open() as held:
            fcntl.flock(held, fcntl.LOCK_EX | fcntl.LOCK_NB)
            busy = self._run(target / "install.sh", "--recover")
            assert_status(busy, 1)
            self.assertIn("another Home Edge Infra lifecycle operation is running", busy.stderr)
        assert_status(self._run(target / "install.sh", "--recover"))
        self.assertEqual(installed.read_text(), original)
        self.assertEqual(installed.stat().st_mode & 0o777, 0o750)
        self.assertEqual(bash_completion.read_text(), original)
        self.assertFalse(zsh_completion.exists())
        self.assertEqual((native.read_bytes(), native.stat().st_gid, native.stat().st_mode & 0o777),
                         (native_before, group, 0o750))
        self.assertEqual(native.stat().st_uid, os.geteuid())
        self.assertFalse(record.exists())
        self.assertFalse(list(self.bin.glob(".hei-restore-*")))

        assert_status(invoke("prepare"))
        write_interface()
        assert_status(invoke("commit", "after-commit"), -signal.SIGKILL)
        self.assertEqual((root / "current").resolve(), target)
        assert_status(invoke("recover", "cleanup"), -signal.SIGKILL)
        self.assertFalse(record.exists())
        self.assertTrue((root / ".hei-activation.cleared").exists())
        assert_status(self._run(target / "install.sh", "--recover"))
        assert_status(self._run(target / "install.sh", "--recover"))
        self.assertEqual([path.read_text() for path in (installed, bash_completion, zsh_completion)], [new] * 3)
        self.assertFalse((root / ".hei-activation.cleared").exists())

    def test_update_from_v014_tag_uses_legacy_lifecycle_and_activates_target(self) -> None:
        old_release = self._seed_active_release()
        old_installer_source = subprocess.check_output(["git", "show", "v0.1.4:install.sh"], cwd=ROOT, text=True)
        old_updater_source = subprocess.check_output(["git", "show", "v0.1.4:scripts/update.sh"], cwd=ROOT, text=True)
        old_installer = self._prepare_installer(old_installer_source, "legacy-install.sh", previous=True)
        # The real v0.1.4 updater resolves install.sh beside itself; stage both historical files there.
        legacy = old_release / "scripts"
        (legacy / "update.sh").write_text(old_updater_source.replace(
            '[[ "$EUID" -eq 0 ]] || fail "run through the Just recipe with sudo"',
            ": # isolated test fixture",
        ).replace('/etc/home-pi-infra/config.yaml', str(self.config_root / "config.yaml")))
        (legacy / "update.sh").chmod(0o755)
        (old_release / "install.sh").write_text(old_installer.read_text())
        (old_release / "install.sh").chmod(0o755)
        (self.config_root / "config.yaml").write_text(self.config.read_text())
        self._make_release_tree("0.1.5")
        for filename in ("pyproject.toml", "uv.lock", "scripts/release.py"):
            data = subprocess.check_output(["git", "show", f"v0.1.5:{filename}"], cwd=ROOT)
            (self.release_tree / filename).write_bytes(data)
        result = self._run(legacy / "update.sh", "update", "0.1.5", env={"FIXTURE_TARGET_VERSION": "0.1.5"})
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_pointer("0.1.5")
        self.assertEqual(self.data.read_text(), "persistent application data\n")
        self.assertIn("Home Pi Infra updated to 0.1.5", result.stdout)

    def _prepare_v015(self) -> Path:
        self.legacy_config.mkdir()
        legacy_data = self.legacy_config / "config.yaml"
        legacy_data.write_text(self.config.read_text())
        legacy_data.chmod(0o600)
        backup = self.legacy_config / "backup"
        backup.mkdir(mode=0o700)
        (backup / "repository.password").write_text("fixture-password\n")
        old = self.legacy_install / "releases/0.1.5"
        (old / "scripts").mkdir(parents=True)
        (old / "ansible").mkdir()
        (old / "VERSION").write_text("0.1.5\n")
        (old / ".release.sha256").write_text("a" * 64 + "\n")
        for filename in ["install.sh", "scripts/update.sh", "scripts/run-stage.sh"]:
            original = subprocess.check_output(["git", "show", f"v0.1.5:{filename}"], cwd=ROOT, text=True)
            target = old / filename
            target.write_text(self._fake_host_paths(original))
            target.chmod(0o755)
        (self.legacy_install / "current").symlink_to(old)
        for filename in ("install.sh", "scripts/update.sh", "scripts/run-stage.sh"):
            tagged = subprocess.check_output(["git", "show", f"v0.1.6:{filename}"], cwd=ROOT, text=True)
            (self.release_tree / filename).write_text(self._fake_host_paths(tagged))
        self.releases.rmdir()
        self.releases.parent.rmdir()
        self.config_root.rmdir()
        return old

    def test_tagged_v015_migration_legacy_rollback_and_reupgrade(self) -> None:
        old = self._prepare_v015()
        config = self.legacy_config / "config.yaml"
        identity = config.stat().st_ino
        commands = self.root / "commands.log"
        failure = self._run(old / "scripts/update.sh", "update", "0.1.6", env={"FIXTURE_FAIL_READINESS": "41"})
        self.assertEqual(failure.returncode, 41, failure.stdout + failure.stderr)
        self.assertEqual((self.legacy_install / "current").resolve(), old)
        self.assertEqual(config.stat().st_ino, identity)
        canonical_pointer = self.releases.parent / "current"
        canonical_inode = canonical_pointer.lstat().st_ino
        legacy_lock = self.root / "run/lock/home-pi-infra-install.lock"
        lock_inode = legacy_lock.stat().st_ino
        result = self._run(old / "scripts/update.sh", "update", "0.1.6")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_pointer("0.1.6")
        self.assertTrue(self.config_root.is_symlink())
        self.assertEqual((self.config_root / "config.yaml").stat().st_ino, identity)
        self.assertEqual(config.stat().st_mode & 0o777, 0o600)
        self.assertIn("hei-activate", commands.read_text())
        self.assertIn("ih0r-d/home-pi-infra/releases/download/v0.1.6/home-pi-infra-0.1.6.tar.gz", commands.read_text())
        self.assertTrue(list(self.logs.glob("migration-*.log")))
        self.assertEqual((self.config_root / "backup/repository.password").read_text(), "fixture-password\n")
        self.assertEqual(self.data.read_text(), "persistent application data\n")
        active = self.releases / "0.1.6"
        result = self._run(active / "scripts/update.sh", "update", "0.1.6", "verbose=true")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ih0r-d/home-edge-infra/releases/download/v0.1.6/SHA256SUMS.edge", commands.read_text())
        result = self._run(active / "scripts/update.sh", "rollback", "0.1.5")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_pointer("0.1.5")
        result = self._run(old / "scripts/update.sh", "update", "0.1.6")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_pointer("0.1.6")
        self.assertEqual(config.stat().st_ino, identity)
        self.assertEqual(canonical_pointer.readlink(), self.legacy_install / "current")
        self.assertEqual(canonical_pointer.lstat().st_ino, canonical_inode)
        self.assertEqual(legacy_lock.stat().st_ino, lock_inode)
        self.assertFalse((self.root / "run/lock/home-edge-infra-install.lock").exists())

    def test_tagged_v015_migration_can_retry_after_interruption(self) -> None:
        old = self._prepare_v015()
        proc = subprocess.Popen(
            ["bash", str(old / "scripts/update.sh"), "update", "0.1.6"],
            env={**self.env, "FIXTURE_DELAY_STAGE": "playbooks/bootstrap.yaml"},
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        )
        output = b""
        try:
            deadline = time.monotonic() + 20
            while b"Fixture stage ready" not in output and proc.poll() is None and time.monotonic() < deadline:
                if select.select([proc.stdout], [], [], 0.1)[0]:
                    output += os.read(proc.stdout.fileno(), 4096)
            self.assertIn(b"Fixture stage ready", output)
            proc.send_signal(signal.SIGTERM)
            remaining, _ = proc.communicate(timeout=8)
            self.assertEqual(proc.returncode, 143, (output + remaining).decode())
            self.assertEqual((self.legacy_install / "current").resolve(), old)
            self.assertEqual(list(self.root.glob("hei-stage.*")), [])
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.communicate()
            proc.stdout.close()
        result = self._run(old / "scripts/update.sh", "update", "0.1.6")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_pointer("0.1.6")

    def test_tagged_v015_migration_refuses_conflict_and_uses_same_lock(self) -> None:
        old = self._prepare_v015()
        self.config_root.mkdir()
        unrelated = self.config_root / "untouched"
        unrelated.touch()
        result = self._run(old / "scripts/update.sh", "update", "0.1.6")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("canonical destination is already in use", result.stderr)
        self.assertTrue(unrelated.exists())
        self.assertEqual((self.legacy_install / "current").resolve(), old)
        with (self.root / "run/lock/home-pi-infra-install.lock").open("w") as held:
            fcntl.flock(held, fcntl.LOCK_EX | fcntl.LOCK_NB)
            result = self._run(old / "scripts/update.sh", "update", "0.1.6")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("another Home Pi Infra installation is running", result.stderr)
        self.assertEqual((self.legacy_install / "current").resolve(), old)

    def test_migrated_release_rejects_v015_rollback(self) -> None:
        self._prepare_v015()
        active = self.legacy_install / "releases/0.1.7"
        self._make_release_tree("0.1.7")
        shutil.copytree(self.release_tree, active)
        self.releases.parent.mkdir()
        self.releases.symlink_to(self.legacy_install / "releases")
        pointer = self.legacy_install / "current"
        pointer.unlink()
        pointer.symlink_to(active)
        (self.releases.parent / "current").symlink_to(pointer)
        self.config_root.symlink_to(self.legacy_config)
        self.assert_rollback_rejected(active, ("0.1.5",))

    def test_tagged_v016_upgrade_failed_activation_and_retry(self) -> None:
        self.tagged_v016_lifecycle()

    @unittest.skipUnless(
        sys.platform == "linux" and Path("/.dockerenv").is_file() and os.environ.get("HEI_TEST_UFW_LIFECYCLE") == "1",
        "Requires an explicitly enabled disposable Linux UFW lifecycle fixture",
    )
    def test_tagged_v016_upgrade_and_rejected_rollback_preserve_real_ufw(self) -> None:
        subprocess.run(["ufw", "--force", "enable"], check=True, capture_output=True, timeout=15)
        for arguments in (
            ("from", "192.0.2.0/24", "to", "any", "port", "22", "proto", "tcp", "comment", "Administrator SSH"),
            ("from", "2001:db8::/64", "to", "any", "port", "22", "proto", "tcp", "comment", "Administrator SSH"),
            ("8443/tcp", "comment", "Administrator service"),
        ):
            subprocess.run(["ufw", "allow", *arguments], check=True, capture_output=True, timeout=15)
        subprocess.run(["ufw", "limit", "22/tcp", "comment", "Administrator SSH limit"],
                       check=True, capture_output=True, timeout=15)
        self.tagged_v016_lifecycle(real_ufw=True)

    def tagged_v016_lifecycle(self, *, real_ufw=False) -> None:
        old = self._seed_active_release("0.1.6")
        (old / "scripts/hei-cli.sh").unlink()
        native_just = str(self.native_just)
        for filename in ("install.sh", "scripts/update.sh", "scripts/run-stage.sh", "scripts/hei.sh"):
            historical = subprocess.check_output(["git", "show", f"v0.1.6:{filename}"], cwd=ROOT, text=True)
            if filename == "scripts/hei.sh":
                historical = historical.replace("/usr/local/bin/just", native_just)
            (old / filename).write_text(self._fake_host_paths(historical))
            (old / filename).chmod(0o755)
        self._make_release_tree("0.1.7")
        launcher = self.release_tree / "scripts/hei.sh"
        launcher.write_text(self._launcher_source(launcher.read_text()))
        identity = self.release_tree / "scripts/release.py"
        identity.write_text(identity.read_text().replace("/opt/{slug}/current",
                            str(self.root / "opt/home-edge-infra/current")))
        (self.release_tree / "ansible/playbooks/tasks").mkdir()
        (self.release_tree / "ansible/playbooks/tasks/provisioning.yaml").write_text(
            (ROOT / "ansible/playbooks/tasks/provisioning.yaml").read_text(),
        )
        installed = self.bin / "hei"
        shutil.copy2(old / "scripts/hei.sh", installed)
        (self.config_root / "config.yaml").write_text(self.config.read_text())
        env = {"FIXTURE_TARGET_VERSION": "0.1.7", "FIXTURE_MANAGE_HEI": "1"}
        if real_ufw:
            self.prepare_firewall_lifecycle(old, env)
        ansible_playbook = old / ".venv/bin/ansible-playbook"
        ansible_playbook.parent.mkdir(parents=True)
        ansible_playbook.touch(mode=0o755)
        historical_launcher = (old / "scripts/hei.sh").read_bytes()

        def verify_previous_release(expected_launcher=historical_launcher):
            self._assert_pointer("0.1.6")
            self.assertEqual(installed.read_bytes(), expected_launcher)
            self.assertEqual((old / "scripts/hei.sh").read_bytes(), historical_launcher)
            trace = self.root / "commands.log"
            offset = len(trace.read_text())
            deploy = self._run(installed, "deploy")
            self.assertEqual(deploy.returncode, 0, deploy.stdout + deploy.stderr)
            self.assertIn("Platform readiness verified", deploy.stdout)
            execution = trace.read_text()[offset:]
            self.assertIn("ansible-playbook playbooks/deploy.yaml", execution)
            self.assertNotIn("playbooks/bootstrap.yaml", execution)

        failed = self._run(installed, "update", "0.1.7", env={**env, "FIXTURE_FAIL_READINESS": "36"})
        self.assertEqual(failed.returncode, 36, failed.stdout + failed.stderr)
        verify_previous_release()

        if not real_ufw:
            bash_completion = self.root / "usr/share/bash-completion/completions/hei"
            zsh_completion = self.root / "usr/local/share/zsh/site-functions/_hei"
            bash_completion.parent.mkdir(parents=True)
            bash_completion.write_text("# Administrator completion\n")
            failed = self._run(installed, "update", "0.1.7", env=env)
            self.assertEqual(failed.returncode, 1, failed.stdout + failed.stderr)
            self.assertIn("Existing file is not managed", failed.stdout + failed.stderr)
            verify_previous_release()
            self.assertEqual(bash_completion.read_text(), "# Administrator completion\n")
            bash_completion.unlink()

            zsh_completion.parent.parent.mkdir(parents=True)
            zsh_completion.parent.symlink_to(self.root, target_is_directory=True)
            failed = self._run(installed, "update", "0.1.7", env=env)
            self.assertEqual(failed.returncode, 1, failed.stdout + failed.stderr)
            self.assertIn("Unsafe installation path", failed.stdout + failed.stderr)
            verify_previous_release()
            self.assertTrue(zsh_completion.parent.is_symlink())
            self.assertFalse(bash_completion.exists())
            zsh_completion.parent.unlink()

            for failure, status in (("FIXTURE_FAIL_LAUNCHER", 37), ("FIXTURE_FAIL_ACTIVATION", 38), ("FIXTURE_FAIL_SWITCH", 39)):
                with self.subTest(failure=failure):
                    failed = self._run(installed, "update", "0.1.7", env={**env, failure: "1"})
                    self.assertEqual(failed.returncode, status, failed.stdout + failed.stderr)
                    verify_previous_release()
                    self.assertFalse(bash_completion.exists())
                    self.assertFalse(zsh_completion.exists())
            process = subprocess.Popen(
                ["bash", str(installed), "update", "0.1.7"],
                env={**self.env, **env, "FIXTURE_INTERRUPT_ACTIVATION": "1"},
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            )
            with process:
                try:
                    output = b""
                    deadline = time.monotonic() + 20
                    while b"Activation synchronized" not in output and process.poll() is None and time.monotonic() < deadline:
                        if select.select([process.stdout], [], [], 0.2)[0]:
                            output += os.read(process.stdout.fileno(), 4096)
                    self.assertIn(b"Activation synchronized", output)
                    process.send_signal(signal.SIGTERM)
                    self.assertEqual(process.wait(timeout=8), 143)
                finally:
                    if process.poll() is None:
                        process.kill()
            verify_previous_release()
            self.assertFalse(bash_completion.exists())
            self.assertFalse(zsh_completion.exists())

        updated = self._run(installed, "update", "0.1.7", env=env)
        self.assertEqual(updated.returncode, 0, updated.stdout + updated.stderr)
        self._assert_pointer("0.1.7")
        active = self.releases / "0.1.7"
        self.assertEqual(self._run(installed, "--version").stdout.strip(), "0.1.7")
        self.assertEqual(self._run(installed, "__complete", "", "apply").stdout.split()[0], "all")
        if real_ufw:
            self.assert_firewall_lifecycle_rules(present=True, product="Home Pi Infra")
            self.run_firewall_fixture(old, env, enabled=False)
            self.assert_firewall_lifecycle_rules(present=True, product="Home Pi Infra")
            firewall_before = self.firewall_state()
        self.assert_rollback_rejected(active, ("0.1.6",))
        if real_ufw:
            self.assertEqual(self.firewall_state(), firewall_before)
        old.rename(self.root / "inactive-release")
        repeated = self._run(installed, "update", "0.1.7", env=env)
        self.assertEqual(repeated.returncode, 0, repeated.stdout + repeated.stderr)
        self._assert_pointer("0.1.7")
        if real_ufw:
            self.run_firewall_fixture(active, env, enabled=False)
            self.assert_firewall_lifecycle_rules(present=False)

    def assert_rollback_rejected(self, active, versions):
        paths = (
            self.config_root / "config.yaml", self.data, self.bin / "hei", self.bin / "just",
            self.root / "usr/share/bash-completion/completions/hei",
            self.root / "usr/local/share/zsh/site-functions/_hei", self.root / "commands.log",
        )
        before = {path: path.read_bytes() if path.exists() else None for path in paths}
        pointer = active.parent.parent / "current"
        identity = pointer.lstat().st_ino
        for version in versions:
            for script, args in (
                (active / "scripts/update.sh", ("rollback", version)),
                (active / "scripts/update.sh", ("update", version)),
                (self.installer, ("--version", version, "--config", str(self.config))),
                (self.installer, ("--version", version, "--config", str(self.config),
                                  "--lifecycle-operation", "rollback", "--reuse-installed-release")),
            ):
                result = self._run(script, *args)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertRegex(result.stderr, "unsupported|cannot downgrade")
                self._assert_pointer("0.1.7")
                self.assertEqual(pointer.lstat().st_ino, identity)
                for path, contents in before.items():
                    self.assertEqual(path.read_bytes() if path.exists() else None, contents, path)

    def prepare_firewall_lifecycle(self, old, env):
        self._script(
            "fixture-firewall",
            "import os, pathlib, subprocess, sys\n"
            "project, tags, *extra = sys.argv[1:]\n"
            "source = pathlib.Path(project) / 'ansible/playbooks'\n"
            "enabled = 'false' if os.environ.get('FIXTURE_FIREWALL_DISABLED') else 'true'\n"
            "args = [os.environ['FIXTURE_ANSIBLE'], '-i', 'localhost,', str(source / 'fixture-firewall.yaml'),\n"
            "        '-e', '{\"samba_enabled\":'+enabled+',\"cockpit_enabled\":'+enabled+',\"tailscale_enabled\":'+enabled+'}']\n"
            "for options in extra: args += ['-e', options]\n"
            "environment = {**os.environ, 'PATH': '/usr/sbin:/usr/bin:/sbin:/bin',\n"
            "               'ANSIBLE_COLLECTIONS_PATH': os.environ['FIXTURE_COLLECTIONS']}\n"
            "raise SystemExit(subprocess.run(args, env=environment, cwd=source, timeout=65).returncode)\n",
        )
        for release in (old, self.release_tree):
            playbooks = release / "ansible/playbooks"
            shutil.copy(ROOT / "tests/fixtures/firewall-lifecycle.yaml", playbooks / "fixture-firewall.yaml")
        tagged = subprocess.check_output(
            ["git", "show", "v0.1.6:ansible/roles/security/tasks/firewall-services.yaml"], cwd=ROOT,
        )
        (old / "ansible/playbooks/firewall-services.yaml").write_bytes(tagged)
        shutil.copy(ROOT / "ansible/roles/security/tasks/firewall-services.yaml",
                    self.release_tree / "ansible/playbooks/firewall-services.yaml")
        current_playbooks = self.release_tree / "ansible/playbooks"
        shutil.copy(ROOT / "ansible/roles/security/tasks/firewall.yaml", current_playbooks)
        playbook = current_playbooks / "fixture-firewall.yaml"
        playbook.write_text(playbook.read_text().replace(
            "  tasks:\n", "  tasks:\n    - name: Reconcile current host firewall\n"
            "      ansible.builtin.import_tasks: firewall.yaml\n",
        ))
        env.update({
            "FIXTURE_ANSIBLE": str(Path(sys.executable).with_name("ansible-playbook")),
            "FIXTURE_COLLECTIONS": os.environ.get("ANSIBLE_COLLECTIONS_PATH", str(ROOT / "ansible/collections")),
        })
        self.run_firewall_fixture(old, env, enabled=True, extra='{"infra_managed_product_name":"Home Pi Infra"}')

    def run_firewall_fixture(self, release, env, *, enabled, extra=None):
        settings = {**self.env, **env}
        if not enabled:
            settings["FIXTURE_FIREWALL_DISABLED"] = "1"
        result = subprocess.run(
            [str(self.bin / "fixture-firewall"), str(release), "", *([extra] if extra else [])],
            env=settings, text=True, capture_output=True, timeout=70,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def firewall_state(self):
        return tuple(Path(path).read_bytes() for path in ("/etc/ufw/user.rules", "/etc/ufw/user6.rules"))

    def assert_firewall_lifecycle_rules(self, *, present, product="Home Edge Infra"):
        result = subprocess.run(["ufw", "status", "numbered"], text=True, capture_output=True, check=True, timeout=10)
        for owner, port in (("Cockpit", "9180"), ("Samba", "445")):
            lines = [
                line for line in result.stdout.splitlines()
                if port in line and f" SEC-03 {owner}" in line
            ]
            self.assertEqual(len(lines), 4 if present else 0, result.stdout)
            self.assertEqual(sum("tailscale0" in line for line in lines), 2 if present else 0, result.stdout)
            if product is not None:
                self.assertTrue(all(line.endswith(f"{product} SEC-03 {owner}") for line in lines), result.stdout)
        ssh_rules = [line for line in result.stdout.splitlines() if line.endswith(("Administrator SSH", "Administrator SSH limit"))]
        self.assertEqual(sum(line.endswith("Administrator SSH") for line in ssh_rules), 2, result.stdout)
        self.assertEqual(sum("LIMIT IN" in line and line.endswith("Administrator SSH limit") for line in ssh_rules),
                         2, result.stdout)
        self.assertEqual(result.stdout.count("Administrator service"), 2, result.stdout)

    def test_repeat_update_keeps_existing_configuration_and_data(self) -> None:
        active = self._seed_active_release("0.1.6")
        (self.config_root / "config.yaml").write_text(self.config.read_text())
        (active / ".release.sha256").write_text(self.digest + "\n")
        for _ in range(2):
            result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config),
                               "--lifecycle-operation", "update", env={"FIXTURE_UNCHANGED": "1"})
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("Changed tasks: 0 | Warnings: 0 | Failed: 0", result.stdout)
            self.assertNotIn("[CHANGED] fixture-pi", result.stdout)
        self._assert_pointer("0.1.6")
        self.assertEqual((self.config_root / "config.yaml").read_text(), self.config.read_text())
        self.assertEqual(self.data.read_text(), "persistent application data\n")

    def test_rollback_reuses_installed_release(self) -> None:
        active = self._seed_active_release("0.1.8")
        self._make_release_tree("0.1.7")
        previous = self.releases / "0.1.7"
        shutil.copytree(self.release_tree, previous)
        (previous / ".release.sha256").write_text("b" * 64 + "\n")
        ansible = previous / ".venv/bin/ansible-playbook"
        ansible.parent.mkdir(parents=True)
        ansible.touch(mode=0o755)
        policy = (ROOT / "install.sh").read_text().replace(
            'case "$1:$2" in', 'case "$1:$2" in\n        0.1.8:0.1.7) return 0 ;;',
        )
        installer = self._prepare_installer(policy, "approved-rollback.sh")
        config = self.config_root / "config.yaml"
        config.write_text(self.config.read_text())
        args = ("--version", "0.1.7", "--config", str(config),
                "--lifecycle-operation", "rollback", "--reuse-installed-release")
        failure = self._run(installer, *args, env={"FIXTURE_FAIL_READINESS": "36"})
        self.assertEqual(failure.returncode, 36, failure.stdout + failure.stderr)
        self._assert_pointer("0.1.8")
        result = self._run(installer, *args)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_pointer("0.1.7")
        active.rename(self.root / "inactive-release")
        result = self._run(previous / "scripts/run-stage.sh", "deploy", "false", str(previous / "ansible"),
                           "--plan", "Readiness", "--run", "Readiness", "--", "true")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        trace = (self.root / "commands.log").read_text()
        self.assertIn(f"--project {previous} --locked ansible-playbook", trace)
        self.assertNotIn("curl ", trace)
        self.assertEqual(self.data.read_text(), "persistent application data\n")

    def test_rollback_rejects_unlisted_versions_before_mutation(self) -> None:
        active = self._seed_active_release("0.1.7")
        for version in ("0.1.4", "0.1.5", "0.1.6", "0.1.7-rc.10"):
            target = self.releases / version
            target.mkdir()
            (target / "VERSION").write_text(version + "\n")
            (target / ".release.sha256").write_text(self.digest + "\n")
        (self.config_root / "config.yaml").write_bytes(self.config.read_bytes())
        self.assert_rollback_rejected(active, ("0.1.4", "0.1.5", "0.1.6", "0.1.7-rc.10"))
        self.assert_rollback_rejected(active, ("0.1.6",))  # Rejection is repeatable.

    def test_failed_release_verification_preserves_pointer_and_configuration(self) -> None:
        self._seed_active_release()
        (self.config_root / "config.yaml").write_text(self.config.read_text())
        result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config), env={"FIXTURE_BAD_SUM": "1"})
        self.assertNotEqual(result.returncode, 0)
        self._assert_pointer("0.1.4")
        self.assertEqual((self.config_root / "config.yaml").read_text(), self.config.read_text())
        self.assertEqual(self.data.read_text(), "persistent application data\n")

    def test_dependency_bootstrap_and_readiness_failures_preserve_active_pointer(self) -> None:
        for failure, code in (("FIXTURE_FAIL_DEPENDENCIES", "31"), ("FIXTURE_FAIL_BOOTSTRAP", "32"),
                              ("FIXTURE_FAIL_READINESS", "33")):
            with self.subTest(failure=failure):
                current = self.root / "opt/home-edge-infra/current"
                current.unlink(missing_ok=True)
                shutil.rmtree(self.releases / "0.1.4", ignore_errors=True)
                shutil.rmtree(self.releases / "0.1.6", ignore_errors=True)
                self._seed_active_release()
                (self.config_root / "config.yaml").write_text(self.config.read_text())
                result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config),
                                   env={failure: code})
                self.assertEqual(result.returncode, int(code), result.stderr)
                self._assert_pointer("0.1.4")
                self.assertEqual((self.config_root / "config.yaml").read_text(), self.config.read_text())
                self.assertEqual(self.data.read_text(), "persistent application data\n")
                if failure == "FIXTURE_FAIL_DEPENDENCIES":
                    self.assertTrue((self.releases / "0.1.6/.release.sha256").is_file())
                    retry = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config))
                    self.assertEqual(retry.returncode, 0, retry.stderr)
                    self._assert_pointer("0.1.6")
                    self.assertEqual(self.data.read_text(), "persistent application data\n")
                shutil.rmtree(self.releases / "0.1.6", ignore_errors=True)

    def test_lock_rejects_unsafe_files_and_preserves_a_busy_inode(self) -> None:
        lock = self.root / "run/lock/home-edge-infra-install.lock"
        args = ("--version", "0.1.6", "--config", str(self.config))
        lock.write_text("original lock contents")
        lock.chmod(0o600)
        original_inode = lock.stat().st_ino
        with lock.open("rb") as held:
            fcntl.flock(held, fcntl.LOCK_EX | fcntl.LOCK_NB)
            busy = self._run(self.installer, *args)
        self.assertNotEqual(busy.returncode, 0)
        self.assertIn("another Home Edge Infra lifecycle operation is running", busy.stderr)
        self.assertEqual(lock.read_text(), "original lock contents")
        self.assertEqual(lock.stat().st_ino, original_inode)
        lock.chmod(0o622)
        unsafe = self._run(self.installer, *args)
        self.assertNotEqual(unsafe.returncode, 0)
        self.assertIn("cannot be group/world writable", unsafe.stderr)
        self.assertEqual(lock.read_text(), "original lock contents")
        lock.unlink()
        lock.symlink_to(self.config)
        unsafe = self._run(self.installer, *args)
        self.assertNotEqual(unsafe.returncode, 0)
        self.assertIn("the lifecycle lock must be a root-owned regular file", unsafe.stderr)
        self.assertEqual(self.config.read_text(), "system_hostname: fixture-pi\nstorage_device_uuid: fixture-uuid\n")

    def test_hei_doctor_and_tailscale_login_with_isolated_host_commands(self) -> None:
        active = self._seed_active_release("0.1.6")
        (self.config_root / "config.yaml").write_text(self.config.read_text())
        (active / "config/defaults/tailscale.yaml").write_text("tailscale_enabled: true\n")
        local_bin = active / ".venv/bin"
        local_bin.mkdir(parents=True)
        for command in ("python", "ansible-playbook"):
            path = local_bin / command
            executable = sys.executable if command == "python" else self.bin / "uv"
            prefix = "" if command == "python" else "ansible-playbook "
            path.write_text(f'#!/bin/sh\nexec "{executable}" {prefix}"$@"\n')
            path.chmod(0o755)
        for command in ("systemctl", "findmnt", "docker"):
            self._script(command, "raise SystemExit(0)\n")
        self._script("hostname", "print('fixture-node')\n")
        self._script("tailscale", "print('Fixture interactive login URL')\n")
        launcher = self._launcher_source((ROOT / "scripts/hei.sh").read_text())
        hei = self.root / "hei"
        hei.write_text(launcher)
        result = self._run(hei, "doctor")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("[OK] Active release: 0.1.6", result.stdout)
        self.assertIn("[OK] Enabled services", result.stdout)
        self.assertIn("All checks passed.", result.stdout)
        self.assertNotIn("tool findmnt available", result.stdout)
        verbose = self._run(hei, "doctor", "verbose=true")
        self.assertEqual(verbose.returncode, 0, verbose.stdout + verbose.stderr)
        self.assertIn("tool findmnt available", verbose.stdout)
        failed = self._run(hei, "doctor", env={"FIXTURE_FAIL_READINESS": "36"})
        self.assertEqual(failed.returncode, 1, failed.stdout + failed.stderr)
        self.assertIn("readiness check failed", failed.stderr)
        self.assertEqual((self.config_root / "config.yaml").read_text(), self.config.read_text())
        if os.geteuid() != 0:
            sudo = self.bin / "sudo"
            sudo.write_text('#!/bin/sh\nprintf "unexpected sudo invocation" >&2\nexit 88\n')
            denied = self._run(hei, "tailscale-login", env={"FIXTURE_UID": str(os.geteuid())})
            self.assertEqual(denied.returncode, 1, denied.stdout + denied.stderr)
            self.assertIn("sudo hei tailscale-login", denied.stderr)
            self.assertNotIn("unexpected sudo invocation", denied.stderr)
            # Only substitute the UID check for the successful, isolated login case.
            recipe = active / "just/network.just"
            recipe.write_text(recipe.read_text().replace('[[ "$EUID" == 0 ]]', "[[ 0 == 0 ]]"))
        login = self._run(hei, "tailscale-login")
        self.assertEqual(login.returncode, 0, login.stdout + login.stderr)
        self.assertIn("[OK] Tailscale is up", login.stdout)
        self.assertIn("Fixture interactive login URL", login.stdout)
        self.assertNotIn("Fixture interactive login URL", "\n".join(log.read_text() for log in self.logs.glob("*.log")))

    def test_verbose_output_is_forwarded_and_logs_remain_protected(self) -> None:
        result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config), "--verbose")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("apt-get update", result.stdout)
        self.assertIn("[CHANGED] fixture-pi", result.stdout)
        self.assertEqual(next(self.logs.glob("install-*.log")).stat().st_mode & 0o777, 0o600)

    def test_bootstrap_installs_only_the_required_apt_packages(self) -> None:
        result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        commands = Path(self.env["FIXTURE_LOG"]).read_text().splitlines()
        self.assertEqual([command for command in commands if command.startswith("apt-get ")], [
            "apt-get update -o APT::Update::Error-Mode=any",
            "apt-get install --yes --no-install-recommends ca-certificates curl python3 python3-venv util-linux",
        ])
        self.assertFalse(any(command.startswith("curl https://astral.sh/uv/") for command in commands))
        self.assertNotIn("curl https://just.systems/install.sh", commands)

    def test_bootstrap_skips_apt_when_tools_are_installed_and_downloads_pinned_toolchain(self) -> None:
        for tool in ("uv", "just"):
            (self.bin / tool).rename(self.bin / f"{tool}-pinned")
        self._script("uv", "print('uv 0.0.0')\n")
        result = self._run(
            self.installer, "--version", "0.1.6", "--config", str(self.config),
            env={"FIXTURE_BASE_TOOLS_INSTALLED": "1"},
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        commands = Path(self.env["FIXTURE_LOG"]).read_text().splitlines()
        self.assertFalse(any(command.startswith("apt-get ") for command in commands))
        self.assertIn("curl https://astral.sh/uv/0.11.6/install.sh", commands)
        self.assertIn("curl https://just.systems/install.sh", commands)
        self.assertIn(
            "install-just --tag 1.59.0 --target aarch64-unknown-linux-musl --to /usr/local/bin",
            commands,
        )

    def test_bootstrap_preserves_an_existing_just_with_a_different_version(self) -> None:
        self._script("just", "print('just 1.0.0')\n")
        just = self.bin / "just"
        original_just = just.read_bytes()
        result = self._run(
            self.installer, "--version", "0.1.6", "--config", str(self.config),
            env={"FIXTURE_BASE_TOOLS_INSTALLED": "1"},
        )
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("the existing Just command has a different version and was preserved", result.stderr)
        self.assertEqual(just.read_bytes(), original_just)
        self.assertFalse(Path(self.env["FIXTURE_LOG"]).exists())
        self.assertFalse(any(self.releases.iterdir()))

    def test_doctor_distinguishes_invalid_configuration_paths_without_repair(self) -> None:
        active = self._seed_active_release("0.1.6")
        config = self.config_root / "config.yaml"
        shutil.copytree(ROOT / "config", active / "config", dirs_exist_ok=True)
        validator = (ROOT / "scripts/validate-config.py").read_text()
        validator = validator.replace(
            "[*reversed(path.parents), path]",
            f"[*(part for part in reversed(path.parents) if part.is_relative_to({str(self.root)!r})), path]",
        ).replace("metadata.st_uid != 0", f"metadata.st_uid != {os.geteuid()}")
        # Root can read mode 000 on Linux. Inject the filesystem error at the
        # same lstat boundary used for inaccessible parent directories.
        validator = validator.replace(
            "            metadata = component.lstat()",
            "            if os.getenv('FIXTURE_DENY_CONFIG') and component == path:\n"
            "                raise PermissionError('fixture unreadable path')\n"
            "            metadata = component.lstat()",
        )
        (active / "scripts/validate-config.py").write_text(validator.replace("import argparse", "import argparse\nimport os"))
        interpreter = active / ".venv/bin/python"
        interpreter.parent.mkdir(parents=True)
        interpreter.write_text(f'#!/bin/sh\nexec "{sys.executable}" "$@"\n')
        interpreter.chmod(0o755)
        for command in ("systemctl", "findmnt", "docker"):
            self._script(command, "raise SystemExit(0)\n")
        launcher = self.root / "hei"
        launcher.write_text(self._launcher_source((ROOT / "scripts/hei.sh").read_text()))
        validator_trace = self.root / "commands.log"
        fixtures = (
            ("missing", "host configuration is missing"),
            ("inaccessible", "inaccessible to the Ansible controller user"),
            ("permissions", "must be owned by root and writable only by its owner"),
            ("symlink", "symbolic links are not allowed"),
        )
        for setup, message in fixtures:
            with self.subTest(setup=setup):
                config.unlink(missing_ok=True)
                if setup == "symlink":
                    config.symlink_to(self.config)
                elif setup != "missing":
                    config.write_text("storage_device_uuid: 12345678-1234-1234-1234-123456789abc\n")
                    config.chmod(0o666 if setup == "permissions" else 0o600)
                env = {"FIXTURE_DENY_CONFIG": "1"} if setup == "inaccessible" else {}
                result = self._run(launcher, "doctor", env=env)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertIn(message, result.stdout + result.stderr)
                self.assertNotIn("All checks passed", result.stdout)
                self.assertFalse(validator_trace.exists())

    def test_apt_transient_failures_are_retried_with_a_bound(self) -> None:
        arguments = ("--version", "0.1.6", "--config", str(self.config))
        for mode, expected_attempts, expected_status in (
            ("exhausted", 3, 100), ("permanent", 1, 100), ("transient", 2, 0), ("network", 3, 100),
            ("mixed_checksum", 1, 100), ("mixed_signature", 1, 100), ("mixed_tls", 1, 100),
            ("mixed_unknown", 1, 100), ("mixed_dpkg", 1, 100), ("unknown", 1, 100), ("other_status", 1, 35),
        ):
            with self.subTest(mode=mode):
                commands = self.root / "commands.log"
                commands.write_text("")
                result = self._run(self.installer, *arguments, env={"FIXTURE_APT_MODE": mode})
                self.assertEqual(result.returncode, expected_status, result.stdout + result.stderr)
                self.assertEqual(commands.read_text().count("apt-get update"), expected_attempts)
                self.assertEqual(result.stderr.count("Temporary package repository failure"), expected_attempts - 1)
                self.assertNotIn("--allow-unauthenticated", commands.read_text())
                self.assertNotIn("Verify-Peer=false", commands.read_text())
                self.assertNotIn("upgrade", commands.read_text())

    def test_default_mode_forwards_warnings_and_keeps_diagnostics_in_log(self) -> None:
        result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config),
                           env={"FIXTURE_WARNING": "1"})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("WARNING: fixture package warning", result.stderr)
        self.assertIn("WARNING: fixture package warning", next(self.logs.glob("install-*.log")).read_text())

    def test_failed_bootstrap_cleans_staging_files_and_key_material(self) -> None:
        key = self.root / "tailscale.auth-key"
        key.write_text("fixture-private-auth-key\n")
        (self.root / "run/home-edge-infra").mkdir(parents=True, mode=0o700)
        result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config),
                           "--tailscale-auth-key-file", str(key), env={"FIXTURE_FAIL_BOOTSTRAP": "34"})
        self.assertEqual(result.returncode, 34)
        self.assertFalse((self.root / "run/home-edge-infra/tailscale.auth-key").exists())
        self.assertFalse(any(self.releases.glob(".staging-*")))
        self.assertNotIn("fixture-private-auth-key", "\n".join(p.read_text(errors="ignore") for p in self.logs.glob("*.log")))

    def test_signal_during_bootstrap_stops_runner_and_preserves_active_release(self) -> None:
        self._seed_active_release()
        command = ["bash", str(self.installer), "--version", "0.1.6", "--config", str(self.config)]
        process = subprocess.Popen(
            command,
            env={**self.env, "FIXTURE_DELAY_STAGE": "playbooks/bootstrap.yaml"},
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        )
        output = b""
        deadline = time.monotonic() + 20
        while b"Fixture stage ready" not in output and time.monotonic() < deadline:
            ready, _, _ = select.select([process.stdout], [], [], 0.2)
            if ready:
                output += os.read(process.stdout.fileno(), 4096)
        self.assertIn(b"Fixture stage ready", output)
        process.send_signal(signal.SIGTERM)
        process.wait(timeout=10)
        output += process.stdout.read()
        process.stdout.close()
        self.assertEqual(process.returncode, 143, output.decode(errors="replace"))
        self._assert_pointer("0.1.4")
        self.assertFalse(any(self.releases.glob(".staging-*")))

    @unittest.skipUnless(sys.platform == "linux", "Requires Linux process-group and lock inspection")
    def test_early_installer_signals_clean_stubborn_process_groups_and_locks(self) -> None:
        marker = self.root / "apt-process"
        self._script(
            "apt-get",
            "import os,pathlib,signal,time\n"
            "signal.signal(signal.SIGTERM, signal.SIG_IGN)\n"
            f"marker=pathlib.Path({str(marker)!r})\n"
            "pending=marker.with_suffix('.pending')\n"
            "pending.write_text(f'{os.getpid()} {os.getpgrp()} {os.path.exists(\"/proc/self/fd/9\")}')\n"
            "pending.replace(marker)\n"
            "time.sleep(90)\n",
        )
        for received in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            for repetition in range(5):
                with self.subTest(signal=received.name, repetition=repetition):
                    marker.unlink(missing_ok=True)
                    master, slave = pty.openpty()
                    process = subprocess.Popen(
                        ["bash", str(self.installer), "--version", "0.1.6", "--config", str(self.config)],
                        stdin=slave, stdout=slave, stderr=slave, start_new_session=True,
                        env={**self.env, "CI": "", "TERM": "xterm"},
                    )
                    os.close(slave)
                    group = None
                    try:
                        deadline = time.monotonic() + 8
                        while not marker.exists() and process.poll() is None and time.monotonic() < deadline:
                            time.sleep(0.02)
                        self.assertTrue(marker.exists(), "APT did not reach its synchronization point")
                        _, group_number, inherited = marker.read_text().split()
                        group = int(group_number)
                        process.send_signal(received)
                        self.assertEqual(process.wait(timeout=5), 128 + received)
                        self.assertEqual(inherited, "False")
                        alive = []
                        for entry in Path("/proc").glob("[0-9]*/stat"):
                            try:
                                stat_fields = entry.read_text().rsplit(")", 1)[1].split()
                            except (FileNotFoundError, ProcessLookupError, PermissionError):
                                continue
                            if stat_fields[0] != "Z" and int(stat_fields[2]) == group:
                                alive.append(entry.parent.name)
                        self.assertEqual(alive, [])
                        with (self.root / "run/lock/home-edge-infra-install.lock").open() as lock:
                            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                        self.assertEqual(list(self.root.glob("home-edge-infra-stage.*")), [])
                    finally:
                        if group is not None:
                            try:
                                os.killpg(group, signal.SIGKILL)
                            except ProcessLookupError:
                                pass
                        if process.poll() is None:
                            process.kill()
                            process.wait()
                        os.close(master)


if __name__ == "__main__":
    unittest.main()
