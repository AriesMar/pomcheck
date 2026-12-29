///|
/// A violation against an actual resolved direct dependency. Line is the
/// one-based policy file line. rule_value is the literal required or denied
/// version for version rules, otherwise empty.
#derive(Eq, Debug, ToJson)
pub(all) struct RuleViolation {
  line : Int32
  rule : String
  rule_value : String
  dependency : ResolvedDependency
}

///|
priv struct DependencyRule {
  line : Int32
  kind : String
  group_id : String
  artifact_id : String
  value : String
}

///|
fn rule_error(line : Int32, message : String) -> PomError {
  PomError::Invalid("rule line \{line}: \{message}")
}

///|
fn parse_rules(text : String) -> Array[DependencyRule] raise PomError {
  if text.length() > 65_536 {
    raise PomError::Invalid("policy exceeds 65536 code units")
  }
  let rules : Array[DependencyRule] = []
  let seen : Map[String, Bool] = Map([])
  let required : Map[String, String] = Map([])
  let mut line_number = 0
  for raw in text.split("\n") {
    line_number += 1
    let line = raw.trim().to_owned()
    if line == "" || line.find("#") == Some(0) {
      continue
    }
    if rules.length() >= 256 {
      raise rule_error(line_number, "too many rules (maximum 256)")
    }
    let tokens : Array[String] = []
    for block in line.split(" ") {
      for piece in block.split("\t") {
        let token = piece.trim().to_owned()
        if token != "" {
          tokens.push(token)
        }
      }
    }
    let kind = tokens[0]
    let has_version = match kind {
      "deny" | "require-managed" => false
      "require-version" | "deny-version" => true
      _ => raise rule_error(line_number, "unknown directive: \{kind}")
    }
    if tokens.length() != (if has_version { 3 } else { 2 }) {
      raise rule_error(
        line_number,
        "expected \{kind} GROUP:ARTIFACT\{if has_version { " VERSION" } else { "" }}",
      )
    }
    let ga = tokens[1]
    let parts = ga.split(":").map(fn(x) { x.to_owned() }).collect()
    if parts.length() != 2 ||
      parts[0] == "" ||
      parts[1] == "" ||
      ga.contains("*") ||
      ga.contains("?") {
      raise rule_error(
        line_number, "expected an exact GROUP:ARTIFACT coordinate",
      )
    }
    let value = if has_version { tokens[2] } else { "" }
    let key = "\{kind} \{ga} \{value}"
    if seen.contains(key) {
      raise rule_error(line_number, "duplicate rule")
    }
    seen[key] = true
    if kind == "require-version" {
      if required.contains(ga) {
        raise rule_error(line_number, "conflicting require-version for \{ga}")
      }
      required[ga] = value
    }
    rules.push({
      line: line_number,
      kind,
      group_id: parts[0],
      artifact_id: parts[1],
      value,
    })
  }
  if rules.length() == 0 {
    raise PomError::Invalid("policy must contain at least one rule")
  }
  rules
}

///|
/// Check a bounded, line-oriented policy against resolved direct dependencies.
/// Each GA rule applies to all type/classifier variants of that GA present
/// in the project. Absent dependencies are not violations; version literals
/// are compared for equality, without Maven range or ordering semantics.
pub fn check_rules(
  root_xml : String,
  supplied : Map[String, String],
  policy : String,
) -> Array[RuleViolation] raise Error {
  let rules = parse_rules(policy)
  let dependencies = resolve_project(root_xml, supplied)
  dependencies.sort_by(fn(a, b) { lexical_key_compare(dep_key(a), dep_key(b)) })
  let violations : Array[RuleViolation] = []
  for rule in rules {
    for dep in dependencies {
      if dep.group_id != rule.group_id || dep.artifact_id != rule.artifact_id {
        continue
      }
      let failed = match rule.kind {
        "deny" => true
        "require-version" => dep.version != rule.value
        "deny-version" => dep.version == rule.value
        "require-managed" => dep.version_source.find("managed:") != Some(0)
        _ => false
      }
      if failed {
        violations.push({
          line: rule.line,
          rule: rule.kind,
          rule_value: rule.value,
          dependency: dep,
        })
      }
    }
  }
  violations
}
