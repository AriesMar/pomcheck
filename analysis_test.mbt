///|
fn analysis_pom(id : String, extra : String) -> String {
  let fields = id.split(":").map(fn(x) { x.to_owned() }).collect()
  "<project xmlns='http://maven.apache.org/POM/4.0.0'><modelVersion>4.0.0</modelVersion><groupId>\{fields[0]}</groupId><artifactId>\{fields[1]}</artifactId><version>\{fields[2]}</version>\{extra}</project>"
}

///|
fn analysis_dep(
  artifact : String,
  version : String,
  extra~ : String = "",
) -> String {
  "<dependency><groupId>demo</groupId><artifactId>\{artifact}</artifactId>\{if version == "" { "" } else { "<version>\{version}</version>" }}\{extra}</dependency>"
}

///|
fn analysis_bom(id : String, managed : String, extra~ : String = "") -> String {
  analysis_pom(
    id,
    "<packaging>pom</packaging>\{extra}<dependencyManagement><dependencies>\{managed}</dependencies></dependencyManagement>",
  )
}

///|
fn analysis_import(artifact : String, version : String) -> String {
  analysis_dep(artifact, version, extra="<type>pom</type><scope>import</scope>")
}

///|
test "BOM diff compares effective imported and explicit management, not root declaration order" {
  let shared_old = analysis_bom(
    "demo:shared-bom:1",
    analysis_dep("core", "1.0") +
    analysis_dep("keep", "5") +
    analysis_dep("removed", "7"),
  )
  let shared_new = analysis_bom(
    "demo:shared-bom:2",
    analysis_dep("added", "8") +
    analysis_dep("keep", "5") +
    analysis_dep("core", "2.0"),
  )
  let variant = analysis_dep("api", "1", extra="<classifier>tests</classifier>")
  let old = analysis_bom(
    "demo:platform:1",
    analysis_import("shared-bom", "1") +
    analysis_dep("api", "$" + "{api.version}") +
    variant,
    extra="<properties><api.version>2.9</api.version></properties>",
  )
  let new = analysis_bom(
    "demo:platform:2",
    variant +
    analysis_dep("api", "$" + "{api.version}") +
    analysis_import("shared-bom", "2"),
    extra="<properties><api.version>2.10</api.version></properties>",
  )
  let old_catalog = { "demo:shared-bom:1": shared_old }
  let new_catalog = { "demo:shared-bom:2": shared_new }
  let diff = @pomcheck.diff_boms(old, old_catalog, new, new_catalog)
  assert_eq(diff.length(), 4)
  assert_eq(diff.map(fn(x) { x.artifact_id }), [
    "added", "api", "core", "removed",
  ])
  assert_eq(diff.map(fn(x) { x.change }), [
    "added", "changed", "changed", "removed",
  ])
  assert_true(diff[0].before is None)
  guard diff[0].after is Some(added) else { fail("missing added management") }
  assert_eq(added.version, "8")
  assert_eq(added.version_source, "managed:demo:shared-bom:2")
  guard diff[1].before is Some(api_before) && diff[1].after is Some(api_after) else {
    fail("missing api change details")
  }
  assert_eq(api_before.version, "2.9")
  assert_eq(api_after.version, "2.10")
  assert_eq(api_before.version_source, "managed:demo:platform:1")
  assert_eq(api_after.version_source, "managed:demo:platform:2")
  assert_eq(diff[1].classifier, "")
  guard diff[2].before is Some(core_before) && diff[2].after is Some(core_after) else {
    fail("missing imported management details")
  }
  assert_eq(core_before.version, "1.0")
  assert_eq(core_after.version, "2.0")
  assert_eq(core_after.version_source, "managed:demo:shared-bom:2")
  guard diff[3].before is Some(removed) else {
    fail("missing removed management")
  }
  assert_eq(removed.version, "7")
  assert_true(diff[3].after is None)
  let same_new = analysis_bom(
    "demo:platform:2",
    analysis_import("shared-bom", "2") + variant + analysis_dep("api", "2.10"),
  )
  assert_eq(@pomcheck.diff_boms(old, old_catalog, same_new, new_catalog), diff)
}

///|
test "BOM diff handles scope-only and type/classifier management without inventing versions" {
  let same = analysis_dep("same", "1")
  let scope_only = analysis_dep("scoped", "", extra="<scope>test</scope>")
  let old = analysis_bom("demo:platform:1", same + scope_only)
  let new = analysis_bom(
    "demo:platform:2",
    same +
    analysis_dep("scoped", "", extra="<scope>runtime</scope>") +
    analysis_dep("same", "2", extra="<type>zip</type>"),
  )
  let diff = @pomcheck.diff_boms(old, {}, new, {})
  assert_eq(diff.length(), 2)
  assert_eq(diff[0].change, "added")
  assert_eq(diff[0].kind, "zip")
  assert_eq(diff[1].artifact_id, "scoped")
  guard diff[1].before is Some(before) && diff[1].after is Some(after) else {
    fail("missing scope-only management")
  }
  assert_eq(before.version, "")
  assert_eq(before.version_source, "")
  assert_eq(before.scope, "test")
  assert_eq(after.scope, "runtime")
  assert_eq(after.version, "")
  assert_eq(after.version_source, "")
}

///|
test "BOM diff resolves each side with its own catalog and rejects missing or invalid POMs" {
  let root = analysis_bom("demo:platform:1", analysis_import("shared", "1"))
  let left = analysis_bom("demo:shared:1", analysis_dep("x", "1"))
  let right = analysis_bom("demo:shared:1", analysis_dep("x", "2"))
  let diff = @pomcheck.diff_boms(root, { "demo:shared:1": left }, root, {
    "demo:shared:1": right,
  })
  assert_eq(diff.length(), 1)
  assert_eq(diff[0].artifact_id, "x")
  let missing = Some(
    @pomcheck.diff_boms(root, {}, root, { "demo:shared:1": right }),
  ) catch {
    _ => None
  }
  assert_true(missing is None)
  let cycle = analysis_bom("demo:shared:1", analysis_import("shared", "1"))
  let cyclic = Some(
    @pomcheck.diff_boms(root, { "demo:shared:1": cycle }, root, {
      "demo:shared:1": right,
    }),
  ) catch {
    _ => None
  }
  assert_true(cyclic is None)
  let malformed = Some(
    @pomcheck.diff_boms("<project>", {}, root, { "demo:shared:1": right }),
  ) catch {
    _ => None
  }
  assert_true(malformed is None)
  let wrong_packaging = Some(
    @pomcheck.resolve_management(analysis_pom("demo:jar:1", ""), {}),
  ) catch {
    _ => None
  }
  assert_true(wrong_packaging is None)
}
