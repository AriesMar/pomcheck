# PomCheck: Maven dependency analysis and inspection with MoonBit

[简体中文](README.md) | English

PomCheck is an offline Maven POM/BOM analysis library and Native CLI built with MoonBit. It supports everyday Java dependency diagnostics, platform BOM upgrade reviews, and CI dependency policy checks. Given a root POM and explicitly supplied parent POMs and BOMs, it returns traceable text and structured JSON without running Maven or automatically downloading Maven artifacts.

> **Status:** Experimental development version, built with AI assistance. The pre-approval baseline is traceable to commit `4a1c264`. BOM comparison, dependency policy checks and their CLI acceptance examples were added after initial project approval. The project has not been submitted for final hackathon acceptance or published on Mooncakes.

## Quick start

Install [MoonBit](https://www.moonbitlang.com/download/) (tested with Moon `0.1.20261218` / moonc `1.0.0-rc3`). From a source checkout:

```sh
moon update
moon check
moon run --target native --frozen cmd/pomcheck -- examples/basic/app.xml demo:bom:1=examples/basic/bom.xml
```

Expected output:

```text
demo:utils:2.3 (compile) via managed:demo:bom:1
```

Add `--json` immediately after `--` for JSON in every mode. Use `--help` for command usage. Explicitly provide a `GROUP:ARTIFACT:VERSION=LOCAL-POM` mapping for each required parent POM and BOM. Coordinates have three nonempty components without surrounding whitespace; unused, well-formed coordinates are allowed.

## Scenario 1: Trace actual dependency versions in a project

After a platform upgrade, some direct dependencies may still use old versions. This example traces nested BOMs, explicit project versions and overridden inherited properties:

```sh
moon run --target native --frozen cmd/pomcheck -- examples/review/app.xml \
  demo:parent:1=examples/review/parent.xml \
  demo:platform:2=examples/review/new-platform.xml \
  demo:shared-bom:2=examples/review/new-shared.xml
```

Observed output:

```text
demo:core:2.0 (compile) via managed:demo:shared-bom:2
demo:api:2.9 (compile) via direct:demo:app:1
demo:foundation:3.1 (compile) via managed:demo:parent:1
demo:legacy:1.5 (compile) via direct:demo:app:1
```

`core` uses version 2.0 from a nested BOM. Although the new platform manages `api` at 2.10, the explicit project pin of 2.9 wins. The child overrides the property for `foundation` to 3.1, while its declaring POM remains the parent. This is declaration provenance, not a full property-origin trace.

## Scenario 2: Compare platform BOMs before an upgrade

Resolve old and new BOMs with independent local catalogs, avoiding accidental reuse of the other version's import:

```sh
moon run --target native --frozen cmd/pomcheck -- bom-diff \
  examples/review/old-platform.xml examples/review/new-platform.xml \
  --old demo:shared-bom:1=examples/review/old-shared.xml \
  --new demo:shared-bom:2=examples/review/new-shared.xml
```

The observed report contains four changes:

| Dependency | Change | Old → new version |
|---|---|---|
| demo:added | added | absent → 8 |
| demo:api | changed | 2.9 → 2.10 |
| demo:core | changed | 1.0 → 2.0 |
| demo:removed | removed | 7 → absent |

Text also shows the declaration source on each side. JSON includes complete `before` and `after` objects; additions omit `before`, removals omit `after`. Unchanged ordinary management entries and the unchanged `tests` classifier entry are not reported.

- Compares local dependency management results, not direct dependencies or transitive trees. An import BOM itself is not an ordinary management entry.
- Identifies entries by group, artifact, type and classifier, sorting deterministically by those fields.
- Compares version strings exactly, not by semantic version ordering. A managed scope change is also reported. Empty managed scope means unspecified and is distinct from explicit `compile`, not a project's effective default scope. A change in provenance alone is ignored if version and scope are unchanged.
- Both root BOMs must declare `<packaging>pom</packaging>`. Scope-only management entries retain empty versions and empty version sources. Missing metadata or unsupported input on either side causes an error rather than a misleading empty diff.

## Scenario 3: Block dependency policy violations in CI

The local policy `examples/review/ci.rules` requires a managed core version of 2.0, API version 2.10, and denies legacy:

```text
# Policy for completing the platform 2 upgrade.
require-version demo:core 2.0
require-managed demo:core
require-version demo:api 2.10
deny demo:legacy
```

```sh
moon run --target native --frozen cmd/pomcheck -- check \
  examples/review/app.xml examples/review/ci.rules \
  demo:parent:1=examples/review/parent.xml \
  demo:platform:2=examples/review/new-platform.xml \
  demo:shared-bom:2=examples/review/new-shared.xml
```

Observed output, with exit status 2:

```text
line 4: require-version 2.10 violated by demo:api [jar] version 2.9 (compile) via direct:demo:app:1
line 5: deny violated by demo:legacy [jar] version 1.5 (compile) via direct:demo:app:1
```

Replace `ci.rules` with `current.rules` in the same command for `No rule violations.` and exit status 0. That policy represents an earlier migration stage where the old API remains permitted and demonstrates a successful check. Violations can also be retrieved using `--json`. Exit statuses: 0 success (no policy violations), 1 invalid/unresolved input, 2 policy violations.

Policies use UTF-8, one rule per line. Blank lines and full-line `#` comments are ignored; ASCII spaces or tabs separate arguments:

| Rule | Meaning |
|---|---|
| `deny G:A` | Deny the dependency |
| `require-version G:A VERSION` | Require an exact version string |
| `deny-version G:A VERSION` | Deny an exact version string |
| `require-managed G:A` | Require actual version provenance from management |

A GA matches all type/classifier variants; an absent dependency does not violate a rule. An explicit version pin violates `require-managed` even if it equals the managed version. Wildcards in GA coordinates are rejected; versions are literal strings, not interpreted as wildcards, ranges or ordering expressions. Empty, invalid, duplicate or conflicting required-version rules are errors. Policies are limited to 256 rules and 65,536 UTF-16 code units (CLI file limit: 262,144 bytes). Violations are emitted in policy order and then dependency identity order.

## Library interface

| API | Purpose |
|---|---|
| `resolve_project(root_xml, supplied)` | Resolve actual direct dependency versions, scopes and sources |
| `resolve_management(root_xml, supplied)` | Resolve the effective local BOM management entries |
| `diff_boms(old_xml, old_supplied, new_xml, new_supplied)` | Return management changes and both declaration sources |
| `check_rules(root_xml, supplied, policy)` | Check resolved direct dependencies and return violations |

`supplied` is a map from Maven coordinates to XML strings; `policy` is the policy text. Dependency records contain group, artifact, version, version source, scope, type and classifier; `direct:<GAV>` or `managed:<GAV>` identifies the declaring POM. Change records contain identity, change type and optional before/after dependencies. Violations contain the rule line, rule type, rule value and actual dependency. Invalid inputs raise errors; rule violations are normal structured results.

The library supports Native and Wasm; the local file-based CLI is Native only.

## Scope and limitations

- Handles Maven POM model 4.0.0, explicit direct dependencies, selected parent inheritance, property substitution, dependency management and nested BOM imports.
- Parent POMs must declare `<packaging>pom</packaging>`. BOM `import` scope is accepted only in dependency management and requires a version. Ordinary management entries may specify only scope when the direct dependency supplies a version.
- Detects missing metadata, cycles, coordinate mismatches, duplicate singleton fields, invalid parent packaging, unsupported profiles and DTDs.
- Inspects direct dependency and dependency management metadata in explicitly supplied POMs only. It is not Maven's effective model builder, and does not resolve transitive dependencies, dependency conflicts or version ranges, activate profiles, use settings, execute plugins, discover a local repository or fetch remote resources. More complex inheritance and interpolation semantics have not been verified.
- A version string is not proof an artifact exists, a vulnerability finding or a license compliance conclusion. Input limits (including 1,000,000 code units per expanded field) and DTD rejection are basic safeguards, not a security audit.

## Run verification

```sh
moon update
moon check --frozen --deny-warn
moon check --target native --frozen --deny-warn
moon test --target wasm --frozen
moon test --target native --frozen
moon build --target wasm --frozen
moon build --target native --frozen
python3 scripts/check_cli.py
```

Integration checks cover the legacy CLI, three complete usage scenarios, JSON, missing BOMs, malformed arguments, and passing, violating and invalid policies with their actual exit statuses.

## License and references

Apache-2.0; see [LICENSE](LICENSE).

- XML dependency: [Milky2018/xml 0.6.1](https://mooncakes.io/docs/Milky2018/xml), [upstream source and license](https://github.com/moonbit-community/xml-mbt) (Apache-2.0). Used as a dependency, not vendored. Its license remains applicable.
- [Apache Maven: Introduction to the Dependency Mechanism](https://maven.apache.org/guides/introduction/introduction-to-dependency-mechanism.html)
- [MoonBit documentation](https://docs.moonbitlang.com/)
