///|
test "literal dependency read while build/plugin dependencies are ignored" {
  let root =
    #|<project xmlns="http://maven.apache.org/POM/4.0.0">
    #|<modelVersion>4.0.0</modelVersion><groupId>example</groupId><artifactId>app</artifactId><version>1</version>
    #|<dependencies><dependency><groupId>org.demo</groupId><artifactId>lib</artifactId><version>2.1</version></dependency></dependencies>
    #|<build><plugins><plugin><dependencies><dependency><groupId>plugin</groupId><artifactId>hidden</artifactId><version>0</version></dependency></dependencies></plugin></plugins></build>
    #|</project>
  let output = @pomcheck.resolve_project(root, {})
  assert_eq(output.length(), 1)
  assert_eq(output[0].group_id, "org.demo")
  assert_eq(output[0].artifact_id, "lib")
  assert_eq(output[0].version, "2.1")
  assert_eq(output[0].version_source, "direct:example:app:1")
}

///|
test "nested project properties are resolved and missing values rejected" {
  let root =
    #|<project><modelVersion>4.0.0</modelVersion><groupId>example</groupId><artifactId>app</artifactId><version>1</version>
    #|<properties><minor>4</minor><lib.version>2.${minor}</lib.version></properties>
    #|<dependencies><dependency><groupId>org.demo</groupId><artifactId>lib</artifactId><version>${lib.version}</version></dependency>
    #|<dependency><groupId>org.demo</groupId><artifactId>self</artifactId><version>${project.version}</version></dependency></dependencies></project>
  let output = @pomcheck.resolve_project(root, {})
  assert_eq(output[0].version, "2.4")
  assert_eq(output[1].version, "1")
  let broken = root.replace(old="${lib.version}", new="${missing}")
  let outcome = Some(@pomcheck.resolve_project(broken, {})) catch { _ => None }
  assert_true(outcome is None)
}

///|
fn pom(gav : String, extra : String) -> String {
  let fields = gav.split(":").map(fn(v) { v.to_owned() }).collect()
  "<project xmlns='http://maven.apache.org/POM/4.0.0'><modelVersion>4.0.0</modelVersion><groupId>\{fields[0]}</groupId><artifactId>\{fields[1]}</artifactId><version>\{fields[2]}</version>\{extra}</project>"
}

///|
fn dependency(artifact : String, version : String) -> String {
  "<dependency><groupId>test</groupId><artifactId>\{artifact}</artifactId>\{if version == "" { "" } else { "<version>\{version}</version>" }}</dependency>"
}

///|
fn dm(deps : String) -> String {
  "<dependencyManagement><dependencies>\{deps}</dependencies></dependencyManagement>"
}

///|
fn deps(deps : String) -> String {
  "<dependencies>\{deps}</dependencies>"
}

///|
fn imported_bom(artifact : String) -> String {
  "<dependency><groupId>test</groupId><artifactId>\{artifact}</artifactId><version>1</version><type>pom</type><scope>import</scope></dependency>"
}

///|
test "child property override updates inherited managed version and explicit version wins" {
  let parent = pom(
    "test:parent:1",
    "<packaging>pom</packaging><properties><lib.version>1</lib.version></properties>" +
    dm(dependency("library", "${lib.version}")),
  )
  let child = pom(
    "test:child:1",
    "<parent><groupId>test</groupId><artifactId>parent</artifactId><version>1</version></parent><properties><lib.version>2</lib.version></properties>" +
    deps(dependency("library", "") + dependency("other", "7")),
  )
  let output = @pomcheck.resolve_project(child, { "test:parent:1": parent })
  assert_eq(output[0].version, "2")
  assert_eq(output[0].version_source, "managed:test:parent:1")
  assert_eq(output[1].version, "7")
  assert_eq(output[1].version_source, "direct:test:child:1")
}

///|
test "BOM import precedence, local override, and nested import source" {
  let bb = pom("test:base:1", dm(dependency("nested", "9")))
  let a = pom(
    "test:bom-a:1",
    dm(
      imported_bom("base") +
      dependency("conflict", "1.1") +
      dependency("local", "3"),
    ),
  )
  let b = pom("test:bom-b:1", dm(dependency("conflict", "1.2")))
  let root = pom(
    "test:app:1",
    dm(imported_bom("bom-a") + imported_bom("bom-b") + dependency("local", "4")) +
    deps(
      dependency("conflict", "") +
      dependency("local", "") +
      dependency("nested", ""),
    ),
  )
  let output = @pomcheck.resolve_project(root, {
    "test:bom-a:1": a,
    "test:bom-b:1": b,
    "test:base:1": bb,
  })
  assert_eq(output[0].version, "1.1")
  assert_eq(output[0].version_source, "managed:test:bom-a:1")
  assert_eq(output[1].version, "4")
  assert_eq(output[1].version_source, "managed:test:app:1")
  assert_eq(output[2].version, "9")
  assert_eq(output[2].version_source, "managed:test:base:1")
}

///|
fn failed(root : String, supplied : Map[String, String]) -> Bool {
  let result = Some(@pomcheck.resolve_project(root, supplied)) catch {
    _ => None
  }
  result is None
}

///|
test "fail closed for unresolved version and missing parent or BOM" {
  let unresolved = pom("test:app:1", deps(dependency("library", "")))
  assert_true(failed(unresolved, {}))
  let missing_bom = pom(
    "test:app:1",
    dm(imported_bom("missing")) + deps(dependency("library", "")),
  )
  assert_true(failed(missing_bom, {}))
  let missing_parent = pom(
    "test:app:1", "<parent><groupId>test</groupId><artifactId>missing</artifactId><version>1</version></parent>",
  )
  assert_true(failed(missing_parent, {}))
}

///|
test "fail closed for property and BOM cycles" {
  let cycle = pom(
    "test:app:1",
    "<properties><a>${b}</a><b>${a}</b></properties>" +
    deps(dependency("library", "${a}")),
  )
  assert_true(failed(cycle, {}))
  let root = pom("test:app:1", dm(imported_bom("A")))
  let a = pom("test:A:1", dm(imported_bom("B")))
  let b = pom("test:B:1", dm(imported_bom("A")))
  assert_true(failed(root, { "test:A:1": a, "test:B:1": b }))
  let root = pom(
    "test:app:1", "<parent><groupId>test</groupId><artifactId>A</artifactId><version>1</version></parent>",
  )
  let a = pom(
    "test:A:1", "<packaging>pom</packaging><parent><groupId>test</groupId><artifactId>B</artifactId><version>1</version></parent>",
  )
  let b = pom(
    "test:B:1", "<packaging>pom</packaging><parent><groupId>test</groupId><artifactId>A</artifactId><version>1</version></parent>",
  )
  assert_true(failed(root, { "test:A:1": a, "test:B:1": b }))
}

///|
test "explicit dependency beats same-key management and classifier is part of key" {
  let d = dependency("mod", "5")
  let management = dependency("mod", "6") +
    "<dependency><groupId>test</groupId><artifactId>mod</artifactId><version>7</version><classifier>tests</classifier></dependency>"
  let root = pom(
    "test:app:1",
    dm(management) +
    deps(
      d +
      "<dependency><groupId>test</groupId><artifactId>mod</artifactId><classifier>tests</classifier></dependency>",
    ),
  )
  let out = @pomcheck.resolve_project(root, {})
  assert_eq(out.length(), 2)
  assert_eq(out[0].version, "5")
  assert_eq(out[1].version, "7")
  assert_eq(out[1].classifier, "tests")
}

///|
test "malformed XML, wrong namespace, profiles, and DTD are rejected" {
  assert_true(failed("<project>", {}))
  assert_true(failed("<project xmlns='urn:fake'/>", {}))
  assert_true(failed(pom("test:app:1", "<profiles/>"), {}))
  assert_true(
    failed("<!DOCTYPE project SYSTEM 'file:///never-read'><project/>", {}),
  )
}

///|
test "explicit catalog identity and inherited parent GAV" {
  let parent = pom(
    "test:parent:1",
    "<packaging>pom</packaging>" + dm(dependency("library", "2")),
  )
  let child =
    #|<project><modelVersion>4.0.0</modelVersion><parent><groupId>test</groupId><artifactId>parent</artifactId><version>1</version></parent><artifactId>child</artifactId>
    #|<dependencies><dependency><groupId>test</groupId><artifactId>library</artifactId></dependency></dependencies></project>
  let output = @pomcheck.resolve_project(child, { "test:parent:1": parent })
  assert_eq(output[0].version, "2")
  assert_true(failed(child, { "test:parent:1": pom("test:wrong:1", "") }))
}

///|
test "a child can override inherited scope without removing the parent's version" {
  let parent = pom(
    "test:parent:1",
    "<packaging>pom</packaging>" + deps(dependency("lib", "3")),
  )
  let edge = "<parent><groupId>test</groupId><artifactId>parent</artifactId><version>1</version></parent>"
  let scoped = dependency("lib", "").replace(
    old="</dependency>",
    new="<scope>test</scope></dependency>",
  )
  let child = pom("test:child:1", edge + deps(scoped))
  let out = @pomcheck.resolve_project(child, { "test:parent:1": parent })
  assert_eq(out.length(), 1)
  assert_eq(out[0].version, "3")
  assert_eq(out[0].version_source, "direct:test:parent:1")
  assert_eq(out[0].scope, "test")
}

///|
test "inherited management supplies a missing version; local scope wins" {
  let parent = pom(
    "test:p:1",
    "<packaging>pom</packaging>" + dm(dependency("lib", "4")),
  )
  let edge = "<parent><groupId>test</groupId><artifactId>p</artifactId><version>1</version></parent>"
  let scoped = dependency("lib", "").replace(
    old="</dependency>",
    new="<scope>runtime</scope></dependency>",
  )
  let root = pom("test:c:1", edge + dm(scoped) + deps(dependency("lib", "")))
  let out = @pomcheck.resolve_project(root, { "test:p:1": parent })
  assert_eq(out[0].version, "4")
  assert_eq(out[0].scope, "runtime")
  assert_eq(out[0].version_source, "managed:test:p:1")
}

///|
test "ambiguous duplicate coordinates and unsupported model versions are rejected" {
  let a = dependency("a", "2")
  assert_true(failed(pom("test:p:1", deps(a + a)), {}))
  assert_true(failed(pom("test:p:1", dm(a + a)), {}))
  assert_true(
    failed(
      pom("test:p:1", "").replace(
        old="4.0.0</modelVersion>",
        new="4.1.0</modelVersion>",
      ),
      {},
    ),
  )
}

///|
test "empty direct list is distinct from unresolved metadata" {
  let out = @pomcheck.resolve_project(
    pom("test:app:1", dm(dependency("unused", "1"))),
    {},
  )
  assert_eq(out.length(), 0)
}

///|
test "ambiguous POM fields and duplicate dependency sections are rejected" {
  let dup_version = dependency("lib", "1").replace(
    old="</dependency>",
    new="<version>2</version></dependency>",
  )
  assert_true(failed(pom("test:app:1", deps(dup_version)), {}))
  let repeated_sections = deps(dependency("a", "1")) +
    deps(dependency("b", "2"))
  assert_true(failed(pom("test:app:1", repeated_sections), {}))
  let repeated_parent = "<parent><groupId>test</groupId><groupId>other</groupId><artifactId>p</artifactId><version>1</version></parent>"
  let parent = pom("test:p:1", "<packaging>pom</packaging>")
  assert_true(
    failed(pom("test:app:1", repeated_parent), { "test:p:1": parent }),
  )
}

///|
test "inherited version sources identify the supplied parent, not child overrides" {
  let parent = pom(
    "test:p:${revision}",
    "<packaging>pom</packaging><properties><revision>1</revision></properties>" +
    dm(dependency("managed", "9")) +
    deps(dependency("inherited", "${revision}")),
  )
  let child = pom(
    "test:app:2",
    "<parent><groupId>test</groupId><artifactId>p</artifactId><version>1</version></parent>" +
    "<properties><revision>2</revision></properties>" +
    deps(dependency("managed", "")),
  )
  let result = @pomcheck.resolve_project(child, { "test:p:1": parent })
  assert_eq(result.length(), 2)
  assert_eq(result[0].version, "2")
  assert_eq(result[0].version_source, "direct:test:p:1")
  assert_eq(result[1].version, "9")
  assert_eq(result[1].version_source, "managed:test:p:1")
}

///|
test "BOM import scope is invalid in the direct dependencies section" {
  let misplaced = pom("test:app:1", deps(imported_bom("bom")))
  assert_true(failed(misplaced, {}))
}

///|
test "scope-only dependency management can supply scope for an explicit version" {
  let scope_only = dependency("lib", "").replace(
    old="</dependency>",
    new="<scope>test</scope></dependency>",
  )
  let root = pom("test:app:1", dm(scope_only) + deps(dependency("lib", "3")))
  let out = @pomcheck.resolve_project(root, {})
  assert_eq(out[0].version, "3")
  assert_eq(out[0].version_source, "direct:test:app:1")
  assert_eq(out[0].scope, "test")
  let still_unresolved = pom(
    "test:app:1",
    dm(scope_only) + deps(dependency("lib", "")),
  )
  assert_true(failed(still_unresolved, {}))
  let versionless_bom = imported_bom("b").replace(
    old="<version>1</version>",
    new="",
  )
  assert_true(failed(pom("test:app:1", dm(versionless_bom)), {}))
}

///|
test "parent projects must declare pom packaging" {
  let edge = "<parent><groupId>test</groupId><artifactId>parent</artifactId><version>1</version></parent>"
  let child = pom("test:app:1", edge + deps(dependency("lib", "")))
  let managed = dm(dependency("lib", "4"))
  assert_true(failed(child, { "test:parent:1": pom("test:parent:1", managed) }))
  assert_true(
    failed(child, {
      "test:parent:1": pom(
        "test:parent:1",
        "<packaging>war</packaging>" + managed,
      ),
    }),
  )
  let valid = pom("test:parent:1", "<packaging>pom</packaging>" + managed)
  assert_eq(
    @pomcheck.resolve_project(child, { "test:parent:1": valid })[0].version,
    "4",
  )
}

///|
test "property expansion size bound includes the final literal suffix" {
  let half = String::make(500_000, 'a')
  let props = "<properties><half>" + half + "</half></properties>"
  let exact = pom(
    "test:app:1",
    props + deps(dependency("lib", "${half}" + half)),
  )
  let result = @pomcheck.resolve_project(exact, {})
  assert_eq(result[0].version.length(), 1_000_000)
  let oversized = pom(
    "test:app:1",
    props + deps(dependency("lib", "${half}" + half + "b")),
  )
  assert_true(failed(oversized, {}))
}

///|
test "every supplied catalog key must be an unambiguous Maven coordinate" {
  let root = pom("test:app:1", deps(dependency("lib", "3")))
  let bom = pom("test:bom:1", "<packaging>pom</packaging>")
  let result = @pomcheck.resolve_project(root, { "test:bom:1": bom })
  assert_eq(result[0].version, "3")
  for key in ["typo", "test::1", "test:bom:", "test:bom:1:extra", "test:bom:1 "] {
    assert_true(failed(root, Map([(key, bom)])))
  }
}
