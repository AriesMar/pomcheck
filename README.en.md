# PomCheck: Maven dependency analysis and inspection with MoonBit

[简体中文](README.md) | English

PomCheck is a Maven dependency analysis and inspection tool built with MoonBit, available as a reusable library and a Native CLI. The current version focuses on offline POM/BOM provenance for direct dependency versions: it accepts a root POM and explicitly supplied parent POMs and BOMs, and reports versions, scopes and declaring POMs as text or structured JSON, without running Maven or downloading Maven artifacts.

> **Status:** An experimental pre-application baseline with AI-assisted maintenance improvements, all made before hackathon approval. It is neither an accepted hackathon deliverable nor a published Mooncakes package. Subsequent work will be recorded as genuine code changes.

## Quick start

Install [MoonBit](https://www.moonbitlang.com/download/) (tested with Moon `0.1.20261218` / moonc `1.0.0-rc3`). From a source checkout, run:

```sh
moon update
moon check
moon run --target native --frozen cmd/pomcheck -- examples/basic/app.xml demo:bom:1=examples/basic/bom.xml
```

Expected output:

```text
demo:utils:2.3 (compile) via managed:demo:bom:1
```

Add `--json` immediately after `--` for JSON. Supply each required parent POM and imported BOM after the root POM as a `GROUP:ARTIFACT:VERSION=LOCAL-POM` argument. Coordinates must have three nonempty components without surrounding whitespace; unused, well-formed coordinates are allowed. Parent projects must declare `<packaging>pom</packaging>`. Detected errors produce a diagnostic on stderr and a nonzero exit status.

## Library interface

`resolve_project(root_xml, supplied)` takes the root XML string and a map from Maven coordinates to XML strings, returning a list of direct dependencies. Each record contains group, artifact, version, version source, scope, type and classifier. Sources `direct:<GAV>` or `managed:<GAV>` identify the POM declaring the version even if a child overrides an inherited property; they do not provide a full property-origin trace.

The library supports Native and Wasm; the local file-based CLI is Native only.

## Scope and limitations

- Handles Maven POM model 4.0.0, explicit direct dependencies, selected parent inheritance, property substitution, dependency management and nested BOM imports.
- BOM `import` scope is accepted only in dependency management and requires a version; ordinary management entries may supply scope alone when the direct dependency supplies a version.
- Detects missing metadata, cycles, coordinate mismatches, duplicate singleton fields, invalid parent packaging, unsupported profiles and DTDs.
- Inspects direct dependency metadata only. It is not Maven's effective model builder, and does not resolve transitive dependencies, dependency conflicts or version ranges, activate profiles, use settings, execute plugins, discover a local repository or fetch remote resources. More complex inheritance and interpolation semantics have not been verified.
- A version string is not proof an artifact exists. Input limits (including 1,000,000 code units per expanded field) and DTD rejection are basic safeguards, not a security audit.

## Roadmap (not implemented)

These directions are planned only. Their scope and implementation will be evaluated after initial project approval:

- **BOM version comparison:** compare dependency management entries in two local BOMs and report additions, removals and version changes.
- **Dependency rule checks:** evaluate explicitly configured coordinate or version rules against resolved direct dependency metadata and report violations.

## Run verification

```sh
moon check --frozen --deny-warn
moon check --target native --frozen --deny-warn
moon test --target wasm --frozen
moon test --target native --frozen
moon build --target wasm --frozen
moon build --target native --frozen
python3 scripts/check_cli.py
```

## License and references

Apache-2.0; see [LICENSE](LICENSE).

- XML dependency: [Milky2018/xml 0.6.1](https://mooncakes.io/docs/Milky2018/xml), [upstream source and license](https://github.com/moonbit-community/xml-mbt) (Apache-2.0). Used as a dependency, not vendored. Its license remains applicable.
- [Apache Maven: Introduction to the Dependency Mechanism](https://maven.apache.org/guides/introduction/introduction-to-dependency-mechanism.html)
- [MoonBit documentation](https://docs.moonbitlang.com/)
