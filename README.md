# PomCheck

An offline MoonBit library and CLI for inspecting direct Maven dependency versions and explaining where they come from.

> **Status:** Experimental pre-application baseline, developed with AI assistance before any hackathon approval. It is not a completed hackathon submission or a published Mooncakes package. Subsequent work will be recorded as actual changes from this baseline.

[中文说明](#中文说明)

## Quick start

Install [MoonBit](https://www.moonbitlang.com/download/) (locally tested with Moon `0.1.20261218` / moonc `1.0.0-rc3`). From a source checkout, run:

```sh
moon check
moon run --target native --frozen cmd/pomcheck -- examples/basic/app.xml demo:bom:1=examples/basic/bom.xml
```

Expected output:

```text
demo:utils:2.3 (compile) via managed:demo:bom:1
```

Add `--json` immediately after `--` for structured output. Supply every required parent and imported BOM as `GROUP:ARTIFACT:VERSION=LOCAL-POM` arguments. Supplied parent projects must declare `<packaging>pom</packaging>`, as Maven requires. The command writes an actionable diagnostic to stderr and exits nonzero on detected errors; it never executes a Maven build or downloads Maven artifacts.

The library entry point is `resolve_project(root_xml, supplied)`. The inputs are XML text and a map from Maven coordinates to XML text. Each returned record includes group, artifact, version, version source, scope, type and classifier. Sources are labeled `direct:<GAV>` or `managed:<GAV>`, identifying the declaring POM, even when a child overrides an inherited version property. The label is not a separate property-origin trace. The library supports both Native and Wasm; the file-based CLI is Native only.

## Scope and validation

The initial implementation handles Maven POM model 4.0.0, explicit direct dependencies, selected parent inheritance, property substitution, dependency management and nested BOM imports, using an explicitly supplied catalog. BOM import scope is accepted only in dependency management and requires a version; ordinary management entries may supply scope without supplying a version when the direct dependency specifies one. Tests cover version/source precedence, identity, missing data, cycles, malformed XML, duplicate singleton fields, unsupported profiles, DTD rejection and inherited fields.

This is **not** Maven's effective model builder or a transitive dependency resolver. It does not implement profile activation, local-repository discovery, remote fetching, Maven settings, plugins or build execution, dependency mediation, or version-range resolution. Version strings are metadata, not proof an artifact exists. More complex Maven inheritance/interpolation semantics have not been verified. Input limits (including a 1,000,000 code-unit bound on each expanded field) and DTD rejection are basic safeguards, not a security audit.

```sh
moon check --frozen --deny-warn
moon check --target native --frozen --deny-warn
moon test --target wasm --frozen
moon test --target native --frozen
moon build --target wasm --frozen
moon build --target native --frozen
python3 scripts/check_cli.py
```

## 中文说明

PomCheck 是一个离线 Maven POM 直接依赖版本检查器，使用 MoonBit 实现。当前是 AI 协助开发的**赛前基础版本**，不是经比赛审核的最终成果，也尚未发布至 Mooncakes；今后的工作以真实代码变更为准。

安装 MoonBit 后，在源码目录执行上面的 Quick start 命令。示例中的 `demo:utils` 版本由显式提供的 BOM 管理，输出会标明版本来源。加 `--json` 可获得结构化结果。根 POM、父 POM 和 BOM 均由调用者提供；库接口直接接收 XML 字符串，命令行仅适用于 Native。

已支持部分父级继承、属性替换、依赖管理、递归 BOM 导入，以及若干错误检查。仅检查直接依赖元数据，不构建 Maven 项目，不下载 Maven 依赖，不解析传递依赖、版本范围或激活 profile，不能替代 Maven 的 effective POM。更复杂的 Maven 语义尚未验证。输入限制和 DTD 拒绝不代表已完成安全审计。

## License and references / 许可与参考资料

Apache-2.0; see [LICENSE](LICENSE).

- XML dependency: [Milky2018/xml 0.6.1](https://mooncakes.io/docs/Milky2018/xml), [upstream source and license](https://github.com/moonbit-community/xml-mbt) (Apache-2.0). It is consumed as a package, not vendored. Its license remains applicable.
- [Apache Maven: Introduction to the Dependency Mechanism](https://maven.apache.org/guides/introduction/introduction-to-dependency-mechanism.html).
- [MoonBit documentation](https://docs.moonbitlang.com/).
