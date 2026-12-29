///|
let usage =
  #|Usage:
  #|  pomcheck [--json] ROOT-POM [GROUP:ARTIFACT:VERSION=LOCAL-POM ...]
  #|  pomcheck [--json] bom-diff OLD-BOM NEW-BOM [--old GAV=LOCAL-POM ...] [--new GAV=LOCAL-POM ...]
  #|  pomcheck [--json] check ROOT-POM POLICY [GAV=LOCAL-POM ...]
  #|Read only explicitly named UTF-8 files. Never downloads Maven dependencies.
  #|Exit status: 0 success, 1 invalid/unresolved input, 2 policy violations.
  #|Example: pomcheck examples/basic/app.xml demo:bom:1=examples/basic/bom.xml

///|
async fn read_text(
  path : String,
  limit : Int64,
  limit_message : String,
) -> String {
  guard @fs.kind(path) is Regular else { fail("not a regular file: \{path}") }
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let n = file.size()
  guard n >= 0L && n <= limit else { fail("\{limit_message}: \{path}") }
  @utf8.decode(file.read_exactly(n.to_int())[:])
}

///|
async fn read_pom(path : String) -> String {
  read_text(path, 2_000_000L, "POM exceeds 2 MB")
}

///|
async fn add_supplied(
  catalog : Map[String, String],
  spec : String,
  total : Int32,
) -> Int32 {
  guard catalog.length() < 128 else { fail("too many supplied POMs") }
  guard spec.find("=") is Some(n) && n > 0 && n + 1 < spec.length() else {
    fail("expected GROUP:ARTIFACT:VERSION=LOCAL-POM")
  }
  let key = spec[:n].to_owned()
  if catalog.contains(key) {
    fail("duplicate catalog key: \{key}")
  }
  let xml = read_pom(spec[n + 1:].to_owned())
  let next = total + xml.length()
  if next > 8_000_000 {
    fail("combined POM text exceeds input budget")
  }
  catalog[key] = xml
  next
}

///|
async fn read_catalog(
  args : Array[String],
  start : Int32,
  root_length : Int32,
) -> Map[String, String] {
  guard args.length() - start <= 128 else { fail("too many supplied POMs") }
  let catalog : Map[String, String] = Map([])
  let mut total = root_length
  for j in start..<args.length() {
    total = add_supplied(catalog, args[j], total)
  }
  catalog
}

///|
fn print_dependencies(
  result : Array[@pom.ResolvedDependency],
  json : Bool,
) -> Unit {
  if json {
    println(@json.to_json(result).stringify())
  } else {
    for d in result {
      let variant = if d.kind == "jar" && d.classifier == "" {
        ""
      } else {
        " [\{d.kind}\{if d.classifier == "" { "" } else { ":" + d.classifier }}]"
      }
      println(
        "\{d.group_id}:\{d.artifact_id}:\{d.version} (\{d.scope})\{variant} via \{d.version_source}",
      )
    }
  }
}

///|
fn identity(
  g : String,
  a : String,
  kind : String,
  classifier : String,
) -> String {
  "\{g}:\{a} [\{kind}\{if classifier == "" { "" } else { ":" + classifier }}]"
}

///|
fn describe_management(row : @pom.ResolvedDependency?) -> String {
  match row {
    None => "-"
    Some(d) => {
      let v = if d.version == "" { "<unspecified version>" } else { d.version }
      let scope = if d.scope == "" { "<unspecified>" } else { d.scope }
      let source = if d.version_source == "" {
        "<no version source>"
      } else {
        d.version_source
      }
      "\{v} (scope=\{scope}) via \{source}"
    }
  }
}

///|
async fn run_bom_diff(args : Array[String], start : Int32, json : Bool) -> Unit {
  guard start + 1 < args.length() else { fail(usage) }
  let old_xml = read_pom(args[start])
  let new_xml = read_pom(args[start + 1])
  let old_catalog : Map[String, String] = Map([])
  let new_catalog : Map[String, String] = Map([])
  let mut old_total = old_xml.length()
  let mut new_total = new_xml.length()
  let mut i = start + 2
  while i < args.length() {
    guard i + 1 < args.length() else {
      fail("BOM catalog options require a following GAV=LOCAL-POM")
    }
    match args[i] {
      "--old" => old_total = add_supplied(old_catalog, args[i + 1], old_total)
      "--new" => new_total = add_supplied(new_catalog, args[i + 1], new_total)
      _ => fail("BOM catalog entries must be prefixed by --old or --new")
    }
    i += 2
  }
  let result = @pom.diff_boms(old_xml, old_catalog, new_xml, new_catalog)
  if json {
    println(@json.to_json(result).stringify())
  } else if result.length() == 0 {
    println("No management changes.")
  } else {
    for c in result {
      println(
        "\{c.change} \{identity(c.group_id, c.artifact_id, c.kind, c.classifier)}: \{describe_management(c.before)} -> \{describe_management(c.after)}",
      )
    }
  }
}

///|
async fn run_rules(args : Array[String], start : Int32, json : Bool) -> Unit {
  guard start + 1 < args.length() else { fail(usage) }
  let root_xml = read_pom(args[start])
  let policy = read_text(
    args[start + 1],
    262_144L,
    "policy file exceeds 262144 bytes",
  )
  let catalog = read_catalog(args, start + 2, root_xml.length())
  let result = @pom.check_rules(root_xml, catalog, policy)
  if json {
    println(@json.to_json(result).stringify())
  } else if result.length() == 0 {
    println("No rule violations.")
  } else {
    for violation in result {
      let d = violation.dependency
      let value = if violation.rule_value != "" {
        " \{violation.rule_value}"
      } else {
        ""
      }
      println(
        "line \{violation.line}: \{violation.rule}\{value} violated by \{identity(d.group_id, d.artifact_id, d.kind, d.classifier)} version \{d.version} (\{d.scope}) via \{d.version_source}",
      )
    }
  }
  if result.length() != 0 {
    @env.exit(2)
  }
}

///|
async fn run() -> Unit {
  let args = @env.args()
  let mut i = 1
  if i < args.length() && (args[i] == "--help" || args[i] == "-h") {
    println(usage)
    return
  }
  let json = i < args.length() && args[i] == "--json"
  if json {
    i += 1
  }
  guard i < args.length() else { fail(usage) }
  match args[i] {
    "bom-diff" => run_bom_diff(args, i + 1, json)
    "check" => run_rules(args, i + 1, json)
    path => {
      let root = read_pom(path)
      let catalog = read_catalog(args, i + 1, root.length())
      let result = @pom.resolve_project(root, catalog)
      print_dependencies(result, json)
    }
  }
}

///|
async fn main {
  run() catch {
    @pom.PomError::Invalid(message) => {
      @stdio.stderr.write(@utf8.encode("pomcheck: \{message}\n"))
      @env.exit(1)
    }
    err => {
      @stdio.stderr.write(@utf8.encode("pomcheck: \{err}\n"))
      @env.exit(1)
    }
  }
}
