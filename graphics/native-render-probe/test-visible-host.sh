#!/usr/bin/env bash
# Optional Linux Vulkan visibility witness. Uses a private Xvfb display
# containing only the original color sample. Never inspects a user's desktop.
set -euo pipefail
: "${PROBE_BINARY:?Absolute compiled native-render-probe path}"
: "${VULKAN_ICD_JSON:?Absolute path of installed Vulkan ICD JSON}"
[[ "$PROBE_BINARY" == /* && -x "$PROBE_BINARY" && "$VULKAN_ICD_JSON" == /* && -f "$VULKAN_ICD_JSON" ]] || exit 2
for app in xvfb-run xwininfo import timeout python3; do command -v "$app" >/dev/null || { echo "Missing tool: $app" >&2; exit 2; }; done
export PROBE_BINARY
export VK_ICD_FILENAMES="$VULKAN_ICD_JSON"
timeout 40s xvfb-run -a -s '-screen 0 640x480x24' python3 - <<'PY'
import os, pathlib, re, subprocess, tempfile, time
with tempfile.TemporaryDirectory(prefix="tmli-native-render-") as td:
    tmp = pathlib.Path(td)
    env = dict(os.environ, XDG_CACHE_HOME=str(tmp/"cache"))
    (tmp/"cache").mkdir()
    seen = set()
    result = 1
    with (tmp/"probe.log").open("w+b") as log:
        proc = subprocess.Popen([env["PROBE_BINARY"], "--phase-frames", "90"],
                                stdout=log, stderr=subprocess.STDOUT, env=env, cwd=tmp)
        try:
            deadline = time.monotonic()+33
            while proc.poll() is None and time.monotonic() < deadline:
                try:
                    tree = subprocess.run(["xwininfo", "-root", "-tree"], text=True,
                        capture_output=True, timeout=.8, check=True, env=env).stdout
                    match = re.search(r'^\s*(0x[0-9a-f]+).*TML native graphics diagnostic \(not game\)',
                                      tree, re.M)
                    if match:
                        p = subprocess.run(["import","-window",match.group(1),"-crop",
                                "1x1+160+90","+repage","-depth","8","txt:-"],
                                text=True, capture_output=True, timeout=.8, check=True, env=env)
                        m = re.search(r'^0,0:.*?(#[0-9A-Fa-f]{6})(?:[0-9A-Fa-f]{2})?\s',p.stdout,re.M)
                        if m:
                            seen.add(m.group(1).upper())
                except (subprocess.SubprocessError, OSError):
                    # Window might not yet exist or could have closed between
                    # the tree query and capture. Only exact colors count.
                    pass
                time.sleep(.025)
            if proc.poll() is None:
                print("Host visibility witness timed out")
            else:
                result = proc.returncode
        finally:
            if proc.poll() is None:
                proc.terminate()
                try: proc.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
            log.flush()
            log.seek(0)
            print(log.read().decode("utf-8",errors="replace"),end="")
    expected={"#FF0000","#00FF00","#0000FF"}
    print("Visible window colors:",", ".join(sorted(seen)))
    passed=result==0 and expected.issubset(seen)
    print("HOST_PRESENTATION_WITNESS", "PASS" if passed else "FAIL", "(private Xvfb, not an iPhone)")
    raise SystemExit(0 if passed else 1)
PY
