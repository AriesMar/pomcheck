"""Test PomCheck through the native CLI, not private library functions."""
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = "examples/basic/app.xml"
BOM = "demo:bom:1=examples/basic/bom.xml"


def run(*args):
    return subprocess.run(
        ["moon", "run", "--target", "native", "--frozen", "cmd/pomcheck", "--", *args],
        cwd=ROOT,
        capture_output=True,
        text=True,
        timeout=90,
    )


def main():
    text = run(APP, BOM)
    assert text.returncode == 0, text.stderr
    assert text.stdout.strip() == "demo:utils:2.3 (compile) via managed:demo:bom:1"

    structured = run("--json", APP, BOM)
    assert structured.returncode == 0, structured.stderr
    assert json.loads(structured.stdout) == [
        {
            "group_id": "demo",
            "artifact_id": "utils",
            "version": "2.3",
            "version_source": "managed:demo:bom:1",
            "kind": "jar",
            "classifier": "",
            "scope": "compile",
        }
    ]

    missing = run(APP)
    assert missing.returncode != 0
    assert not missing.stdout.strip()
    assert "missing supplied POM: demo:bom:1" in missing.stderr, missing.stderr
    invalid_key = run(APP, BOM, "typo=examples/basic/bom.xml")
    assert invalid_key.returncode != 0
    assert not invalid_key.stdout.strip()
    assert "invalid supplied POM GAV: typo" in invalid_key.stderr, invalid_key.stderr
    print("CLI checks passed")


if __name__ == "__main__":
    main()
