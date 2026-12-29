# PomCheck：基于 MoonBit 的 Maven 依赖分析与检查工具

[English](README.en.md) | 简体中文

PomCheck 是一个使用 MoonBit 实现的 Maven 依赖分析与检查工具，提供可复用的库接口和 Native 命令行工具。当前版本聚焦离线 POM/BOM 直接依赖版本溯源：接收根 POM 和显式提供的父 POM、BOM，输出版本、作用域及声明来源，支持文本和结构化 JSON，无需运行 Maven 或下载 Maven 依赖。

> **状态：** 当前为赛前实验性基线及维护改进，由 AI 协助开发，均发生于比赛立项审核之前。尚非比赛验收成果，也未发布到 Mooncakes。后续开发以真实代码变更记录为准。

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

在命令的 `--` 后添加 `--json` 即可获取 JSON。根 POM 后依次传入所需的 `GROUP:ARTIFACT:VERSION=LOCAL-POM` 参数，明确提供父 POM 和导入的 BOM。坐标由三个非空字段组成，字段首尾不能包含空白；可提供未使用的合法坐标。父项目必须声明 `<packaging>pom</packaging>`。遇到检测出的错误会向 stderr 输出诊断并以非零状态退出。

## 库接口

`resolve_project(root_xml, supplied)` 接收根 XML 字符串，以及从 Maven 坐标到 XML 字符串的映射，返回直接依赖列表。记录包括 group、artifact、version、version source、scope、type 和 classifier。来源 `direct:<GAV>` 或 `managed:<GAV>` 标明声明该版本的 POM；即使子项目覆盖继承的属性，也仍保留声明者身份，但不提供完整的属性来源链。

库支持 Native 和 Wasm，读取本地文件的命令行工具仅支持 Native。

## 能力与限制

- 支持 Maven POM model 4.0.0 的显式直接依赖、部分父级继承、属性替换、依赖管理和递归 BOM 导入。
- BOM 的 `import` 作用域仅适用于依赖管理且须指定版本；普通管理条目可只指定作用域，由直接依赖提供版本。
- 检测缺失元数据、循环、坐标不符、重复单例字段、非法父包装、不支持的 profile 和 DTD 等错误。
- 仅检查直接依赖元数据，不实现 Maven effective model builder、传递依赖解析、依赖冲突仲裁、版本范围解析、profile 激活、settings、插件执行、本地仓库自动发现或远程下载。更复杂的继承与插值语义尚未验证。
- 版本字符串不是制品存在的证明。输入限额（包括每个插值字段最多 1,000,000 个代码单元）与 DTD 拒绝是基础防护，不代表已完成安全审计。

## 路线图（尚未实现）

以下方向尚处于规划阶段，待项目初审通过后再评估范围并开发：

- **BOM 版本差异分析：** 比较两个本地 BOM 中的依赖管理条目，报告新增、移除和版本变化。
- **依赖规则检查：** 基于解析后的直接依赖元数据，检查明确配置的坐标或版本规则，并报告不符合规则的条目。

## 运行验证

```sh
moon check --frozen --deny-warn
moon check --target native --frozen --deny-warn
moon test --target wasm --frozen
moon test --target native --frozen
moon build --target wasm --frozen
moon build --target native --frozen
python3 scripts/check_cli.py
```

## 许可证与参考资料

Apache-2.0，详见 [LICENSE](LICENSE)。

- XML 依赖：[Milky2018/xml 0.6.1](https://mooncakes.io/docs/Milky2018/xml)，[上游源码及许可证](https://github.com/moonbit-community/xml-mbt)（Apache-2.0）。通过依赖包使用，未将源码复制进本项目；上游许可证仍适用。
- [Apache Maven：依赖机制](https://maven.apache.org/guides/introduction/introduction-to-dependency-mechanism.html)
- [MoonBit 文档](https://docs.moonbitlang.com/)
