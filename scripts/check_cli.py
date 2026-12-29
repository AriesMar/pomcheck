"""Test PomCheck through the native CLI, not private library functions."""
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = "examples/basic/app.xml"
BOM = "demo:bom:1=examples/basic/bom.xml"
REVIEW = "examples/review"
REVIEW_APP = f"{REVIEW}/app.xml"
REVIEW_CATALOG = (
    f"demo:parent:1={REVIEW}/parent.xml",
    f"demo:platform:2={REVIEW}/new-platform.xml",
    f"demo:shared-bom:2={REVIEW}/new-shared.xml",
)
DIFF = (
    "bom-diff",
    f"{REVIEW}/old-platform.xml",
    f"{REVIEW}/new-platform.xml",
    "--old",
    f"demo:shared-bom:1={REVIEW}/old-shared.xml",
    "--new",
    f"demo:shared-bom:2={REVIEW}/new-shared.xml",
)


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
    # Scenario 1: nested BOM source, explicit pin, inherited property override.
    traced = run("--json", REVIEW_APP, *REVIEW_CATALOG)
    assert traced.returncode == 0, traced.stderr
    dependencies = {d["artifact_id"]: d for d in json.loads(traced.stdout)}
    assert set(dependencies) == {"core", "api", "foundation", "legacy"}
    assert (dependencies["core"]["version"], dependencies["core"]["version_source"]) == ("2.0", "managed:demo:shared-bom:2")
    assert (dependencies["api"]["version"], dependencies["api"]["version_source"]) == ("2.9", "direct:demo:app:1")
    assert (dependencies["foundation"]["version"], dependencies["foundation"]["version_source"]) == ("3.1", "managed:demo:parent:1")

    # Scenario 2: independent BOM catalogs and a meaningful set of changes.
    diff_text = run(*DIFF)
    assert diff_text.returncode == 0, diff_text.stderr
    for term in ("added", "removed", "changed", "demo:api", "2.9", "2.10", "managed:demo:shared-bom:2"):
        assert term in diff_text.stdout, diff_text.stdout
    diff_json = run("--json", *DIFF)
    assert diff_json.returncode == 0, diff_json.stderr
    changes = json.loads(diff_json.stdout)
    assert [(x["change"], x["artifact_id"], x["classifier"]) for x in changes] == [
        ("added", "added", ""), ("changed", "api", ""),
        ("changed", "core", ""), ("removed", "removed", ""),
    ]
    assert "before" not in changes[0] and changes[0]["after"]["version"] == "8"
    assert changes[1]["before"]["version"] == "2.9"
    assert changes[1]["after"]["version"] == "2.10"
    assert changes[2]["before"]["version_source"] == "managed:demo:shared-bom:1"
    assert changes[2]["after"]["version_source"] == "managed:demo:shared-bom:2"
    assert "after" not in changes[3]
    missing_new = run("--json", *DIFF[:-2])
    assert missing_new.returncode == 1 and not missing_new.stdout.strip()
    assert "missing supplied POM: demo:shared-bom:2" in missing_new.stderr
    malformed_catalog = run(*DIFF, "--old")
    assert malformed_catalog.returncode == 1 and not malformed_catalog.stdout.strip()

    # Scenario 3: a CI gate sees the actual direct pin, not the managed BOM version.
    blocked = run("--json", "check", REVIEW_APP, f"{REVIEW}/ci.rules", *REVIEW_CATALOG)
    assert blocked.returncode == 2, (blocked.returncode, blocked.stderr, blocked.stdout)
    violations = json.loads(blocked.stdout)
    assert [(v["line"], v["rule"], v["dependency"]["artifact_id"]) for v in violations] == [
        (4, "require-version", "api"), (5, "deny", "legacy")
    ]
    assert violations[0]["rule_value"] == "2.10"
    assert violations[0]["dependency"]["version"] == "2.9"
    assert violations[0]["dependency"]["version_source"] == "direct:demo:app:1"
    blocked_text = run("check", REVIEW_APP, f"{REVIEW}/ci.rules", *REVIEW_CATALOG)
    assert blocked_text.returncode == 2, blocked_text.stderr
    assert "require-version" in blocked_text.stdout and "2.9" in blocked_text.stdout
    assert "deny" in blocked_text.stdout and "demo:legacy" in blocked_text.stdout
    passing = run("--json", "check", REVIEW_APP, f"{REVIEW}/current.rules", *REVIEW_CATALOG)
    assert passing.returncode == 0 and json.loads(passing.stdout) == []
    bad_rule = run("--json", "check", REVIEW_APP, f"{REVIEW}/invalid.rules", *REVIEW_CATALOG)
    assert bad_rule.returncode == 1 and not bad_rule.stdout.strip()
    assert "rule line 1" in bad_rule.stderr
    print("CLI checks passed: legacy, nested provenance, independent BOM diff, diagnostics, policy pass/violation/invalid.")


if __name__ == "__main__":
    main()
