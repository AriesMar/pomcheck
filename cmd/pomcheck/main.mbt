///|
let usage =
  #|Usage: pomcheck [--json] ROOT-POM [GROUP:ARTIFACT:VERSION=LOCAL-POM ...]
  #|Read only explicitly named UTF-8 POM files. Never downloads dependencies.
  #|Example: pomcheck examples/basic/app.xml demo:bom:1=examples/basic/bom.xml

///|
async fn read_pom(path : String) -> String {
  guard @fs.kind(path) is Regular else { fail("not a regular file: \{path}") }
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let n = file.size()
  guard n >= 0L && n <= 2_000_000L else { fail("POM exceeds 2 MB: \{path}") }
  @utf8.decode(file.read_exactly(n.to_int())[:])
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
  let root = read_pom(args[i])
  i += 1
  guard args.length() - i <= 128 else { fail("too many supplied POMs") }
  let catalog : Map[String, String] = Map([])
  let mut total = root.length()
  for j in i..<args.length() {
    let spec = args[j]
    guard spec.find("=") is Some(n) && n > 0 && n + 1 < spec.length() else {
      fail("expected GROUP:ARTIFACT:VERSION=LOCAL-POM")
    }
    let key = spec[:n].to_owned()
    if catalog.contains(key) {
      fail("duplicate catalog key: \{key}")
    }
    let xml = read_pom(spec[n + 1:].to_owned())
    total += xml.length()
    if total > 8_000_000 {
      fail("combined POM text exceeds input budget")
    }
    catalog[key] = xml
  }
  let result = @pom.resolve_project(root, catalog)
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
