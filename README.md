# PomCheck：基于 MoonBit 的 Maven 依赖分析与检查工具

[English](README.en.md) | 简体中文

PomCheck 是一个使用 MoonBit 实现的离线 Maven POM/BOM 分析库及 Native 命令行工具。面向日常 Java 项目依赖诊断、平台 BOM 升级评估和 CI 依赖规则检查，读取根 POM 及显式提供的父 POM、BOM，输出可追溯的文本和结构化 JSON，无需运行 Maven，也不会自动下载 Maven 制品。

> **状态：** 实验性开发版本，由 AI 协助开发。赛前版本可追溯至提交 `4a1c264`；项目初审通过后新增了 BOM 差异分析、依赖规则检查及对应的命令行验收用例。尚未提交比赛最终验收，也未发布到 Mooncakes。

## 快速开始

安装 [MoonBit](https://www.moonbitlang.com/download/)（验证使用 Moon `0.1.20261218` / moonc `1.0.0-rc3`），在源码目录运行：

```sh
moon update
moon check
moon run --target native --frozen cmd/pomcheck -- examples/basic/app.xml demo:bom:1=examples/basic/bom.xml
```

示例输出：

```text
demo:utils:2.3 (compile) via managed:demo:bom:1
```

在命令的 `--` 后添加 `--json` 可获得 JSON；所有模式均支持这一选项。使用 `--help` 查看命令用法。命令需要显式指定每个所需父 POM 和 BOM 的 `GROUP:ARTIFACT:VERSION=LOCAL-POM` 映射。坐标由三个非空字段组成，字段首尾不得包含空白；可提供未使用的合法坐标。

## 场景 1：定位实际项目中的依赖版本来源

平台升级后，某些直接依赖仍然使用旧版本。使用同一组示例 POM，可以追踪嵌套 BOM、项目显式版本和继承属性覆盖：

```sh
moon run --target native --frozen cmd/pomcheck -- examples/review/app.xml \
  demo:parent:1=examples/review/parent.xml \
  demo:platform:2=examples/review/new-platform.xml \
  demo:shared-bom:2=examples/review/new-shared.xml
```

实际输出：

```text
demo:core:2.0 (compile) via managed:demo:shared-bom:2
demo:api:2.9 (compile) via direct:demo:app:1
demo:foundation:3.1 (compile) via managed:demo:parent:1
demo:legacy:1.5 (compile) via direct:demo:app:1
```

`core` 使用嵌套 BOM 的 2.0；尽管新平台管理的 `api` 是 2.10，项目显式固定的版本 2.9 优先；`foundation` 的属性由子项目覆盖至 3.1，但声明版本的 POM 仍是父项目。输出表示声明来源，并非完整的属性来源链。

## 场景 2：在升级前比较两个平台 BOM

使用两个相互独立的本地目录映射分别解析新旧 BOM，不会把不同版本的导入坐标混用：

```sh
moon run --target native --frozen cmd/pomcheck -- bom-diff \
  examples/review/old-platform.xml examples/review/new-platform.xml \
  --old demo:shared-bom:1=examples/review/old-shared.xml \
  --new demo:shared-bom:2=examples/review/new-shared.xml
```

实际报告包含四条差异：

| 依赖 | 变化 | 旧版本 → 新版本 |
|---|---|---|
| demo:added | added | 无 → 8 |
| demo:api | changed | 2.9 → 2.10 |
| demo:core | changed | 1.0 → 2.0 |
| demo:removed | removed | 7 → 无 |

文本还包含每一边的声明来源；JSON 保留完整的 `before` 和 `after` 对象，新增条目省略 `before`，移除条目省略 `after`。未发生变化的普通管理条目和 `tests` classifier 条目不会出现在报告中。

- 比较本地依赖管理结果，而非直接依赖或传递依赖树。导入 BOM 本身不当作普通管理条目。
- 以 group、artifact、type 和 classifier 区分条目，输出按此顺序确定地排序。
- 版本按原始字符串精确比较，不推断版本大小；管理作用域变化也报告。管理条目的空作用域表示未声明，区别于显式 `compile`，并非项目最终生效的默认作用域。只有来源变化而版本、作用域均不变时不计入差异。
- 根 BOM 必须声明 `<packaging>pom</packaging>`；只指定作用域的管理条目保留空版本及空版本来源。任一侧资料缺失或出现不支持的输入时返回错误，不报告伪正常空差异。

## 场景 3：在 CI 中阻止违反依赖策略的提交

本地策略文件 `examples/review/ci.rules` 要求核心依赖由 BOM 管理且版本为 2.0，API 版本为 2.10，并禁用 legacy：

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

实际输出及退出状态 2：

```text
line 4: require-version 2.10 violated by demo:api [jar] version 2.9 (compile) via direct:demo:app:1
line 5: deny violated by demo:legacy [jar] version 1.5 (compile) via direct:demo:app:1
```

将同一命令的 `ci.rules` 替换为 `current.rules`，会输出 `No rule violations.` 并返回 0；这份策略模拟尚允许旧 API 的迁移阶段，以展示明确的合规结果。违规结果也可通过 `--json` 获取。状态码：0 成功（规则无违规），1 输入、解析或解析依赖错误，2 发现规则违规。

策略文件支持 UTF-8，每行一个规则；忽略空行和整行 `#` 注释，以 ASCII 空格或 Tab 分隔参数：

| 规则 | 含义 |
|---|---|
| `deny G:A` | 禁用此依赖 |
| `require-version G:A VERSION` | 要求精确版本字符串 |
| `deny-version G:A VERSION` | 禁用精确版本字符串 |
| `require-managed G:A` | 要求实际版本由依赖管理提供 |

坐标匹配同一 GA 的所有 type/classifier 变体；不存在的依赖不算违规。即使显式版本与管理版本相同，`require-managed` 仍判定显式固定版本违规。GA 坐标不允许通配符；版本仅为字面字符串，不解析为通配符、范围或大小比较表达式。空策略、无效或重复规则、相冲突的强制版本规则会报错。策略最多 256 条规则、65,536 个 UTF-16 代码单元（CLI 磁盘文件最多 262,144 字节）。规则按文件顺序、同一规则下按依赖标识顺序生成违规结果。

## 库接口

| 接口 | 用途 |
|---|---|
| `resolve_project(root_xml, supplied)` | 解析直接依赖的实际版本、作用域及来源 |
| `resolve_management(root_xml, supplied)` | 解析本地 BOM 生效的管理条目 |
| `diff_boms(old_xml, old_supplied, new_xml, new_supplied)` | 输出管理条目变更及两侧来源 |
| `check_rules(root_xml, supplied, policy)` | 对解析后的直接依赖执行策略，返回违规记录 |

`supplied` 为 Maven 坐标到 XML 字符串的映射，`policy` 为策略文本。依赖记录包含 group、artifact、version、version source、scope、type 和 classifier；`direct:<GAV>` 或 `managed:<GAV>` 标识版本声明者。差异记录包含依赖标识、变化类型及可选的前后依赖记录；违规记录包含行号、规则类型、规则值及实际依赖信息。输入错误通过异常返回，规则违规是正常的结构化结果。

库支持 Native 和 Wasm；直接读取本地文件的命令行工具仅支持 Native。

## 能力与限制

- 支持 Maven POM model 4.0.0 的显式直接依赖、部分父级继承、属性替换、依赖管理和递归 BOM 导入。
- 父项目须声明 `<packaging>pom</packaging>`。BOM 的 `import` 作用域仅适用于依赖管理且须指定版本；普通管理条目可只指定作用域，由直接依赖提供版本。
- 检测缺失元数据、循环、坐标不符、重复单例字段、非法父包装、不支持的 profile 和 DTD 等错误。
- 仅检查显式提供的 POM 中的直接依赖与依赖管理元数据，不实现 Maven effective model builder、传递依赖解析、依赖冲突仲裁、版本范围解析、profile 激活、settings、插件执行、本地仓库自动发现或远程下载。更复杂的继承与插值语义尚未验证。
- 版本字符串不是制品存在的证明、漏洞判定或许可证合规结论。输入限额（包括每个插值字段最多 1,000,000 个代码单元）与 DTD 拒绝是基础防护，不代表已完成安全审计。

## 运行验证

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

集成检查覆盖旧版 CLI、三个完整使用场景、JSON、缺失 BOM、非法参数、违规/合规/无效策略，且验证真实退出状态。

## 许可证与参考资料

Apache-2.0，详见 [LICENSE](LICENSE)。

- XML 依赖：[Milky2018/xml 0.6.1](https://mooncakes.io/docs/Milky2018/xml)，[上游源码及许可证](https://github.com/moonbit-community/xml-mbt)（Apache-2.0）。通过依赖包使用，未将源码复制进本项目；上游许可证仍适用。
- [Apache Maven：依赖机制](https://maven.apache.org/guides/introduction/introduction-to-dependency-mechanism.html)
- [MoonBit 文档](https://docs.moonbitlang.com/)
