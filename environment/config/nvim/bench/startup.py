"""Time fresh Neovim processes with a warm filesystem and prebuilt Vex bundle."""
import argparse
import json
import os
from pathlib import Path
import pty
import select
import statistics
import subprocess
import tempfile
import time

CONFIG = Path(__file__).resolve().parents[1]
CHECK = """lua vim.api.nvim_create_autocmd('VimEnter', {once=true, callback=function()
  vim.schedule(function()
    local v = package.loaded['ui.vex']
    if vim.v.errmsg ~= '' or not v or v._last_build_error or not v._bundle
       or vim.fn.exists(':AgentNative') ~= 2 or vim.g.mapleader ~= ',' or vim.o.tabstop ~= 2
       or not package.loaded['config.diagnostics'] then vim.cmd('cquit') end
    vim.cmd('qa!')
  end)
end})"""


def launch(log, interactive):
    cmd = [os.environ.get("NVIM_BIN", "nvim"), "-i", "NONE", "--startuptime", str(log), "--cmd", CHECK]
    env = dict(os.environ, XDG_CONFIG_HOME=str(CONFIG.parent), NVIM_APPNAME="nvim")
    if interactive:
        master, slave = pty.openpty()
        env["TERM"] = "xterm-256color"
        try:
            with subprocess.Popen(cmd, env=env, stdin=slave, stdout=slave, stderr=slave,
                                  start_new_session=True) as child:
                deadline = time.monotonic() + 15
                try:
                    while child.poll() is None:
                        if time.monotonic() > deadline:
                            raise TimeoutError("Neovim startup timed out")
                        if select.select([master], [], [], 0.05)[0]:
                            os.read(master, 65536)
                    if child.returncode:
                        raise RuntimeError("Neovim TUI startup checks failed")
                finally:
                    if child.poll() is None:
                        child.kill()
        finally:
            os.close(master)
            os.close(slave)
    else:
        subprocess.run(cmd + ["--headless"], env=env, check=True, timeout=15)
    markers = [line for line in log.read_text().splitlines() if "NVIM STARTED" in line]
    if not markers:
        raise RuntimeError("Missing NVIM STARTED timing")
    return float(markers[-1].split()[0])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runs", type=int, default=20)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("--tolerance", type=float, default=10, help="allowed median regression in percent")
    args = parser.parse_args()
    if args.runs < 1 or args.tolerance < 0:
        parser.error("runs must be positive and tolerance nonnegative")
    result = {}
    baseline = json.loads(args.baseline.read_text()) if args.baseline else {}
    failed = []
    with tempfile.TemporaryDirectory() as tmp:
        for mode in ("headless", "tui"):
            samples = [launch(Path(tmp) / f"{mode}-{i}", mode == "tui") for i in range(args.runs + 2)][2:]
            median = statistics.median(samples)
            result[mode] = {"median_ms": median, "samples_ms": samples}
            print(f"{mode}: {median:.2f} ms median ({len(samples)} runs, two warmups)", flush=True)
            if args.baseline:
                delta = 100 * (median / baseline[mode]["median_ms"] - 1)
                print(f"  {delta:+.1f}% vs baseline")
                if delta > args.tolerance:
                    failed.append(mode)
    if args.output:
        args.output.write_text(json.dumps(result, indent=2) + "\n")
    if failed:
        raise SystemExit("Startup regression in " + ", ".join(failed))


if __name__ == "__main__":
    main()
