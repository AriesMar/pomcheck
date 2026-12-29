///|
test "dependency rules inspect actual resolved direct versions and all classifier variants" {
  let bom = analysis_bom(
    "demo:platform:1",
    analysis_dep("core", "2.0") + analysis_dep("legacy", "2.0"),
  )
  let deps = analysis_dep("core", "") +
    analysis_dep("legacy", "1.5") +
    analysis_dep("legacy", "1.5", extra="<classifier>tests</classifier>") +
    analysis_dep("unconfigured", "3")
  let root = analysis_pom(
    "demo:app:1",
    "<dependencyManagement><dependencies>\{analysis_import("platform", "1")}</dependencies></dependencyManagement><dependencies>\{deps}</dependencies>",
  )
  let catalog = { "demo:platform:1": bom }
  let policy =
    #|# check our direct dependencies
    #|require-version demo:core 2.0
    #|deny demo:legacy
    #|deny-version demo:legacy 1.5
    #|require-managed demo:legacy
    #|require-version demo:absent 7
  let violations = @pomcheck.check_rules(root, catalog, policy)
  assert_eq(violations.length(), 6)
  assert_eq(violations.map(fn(v) { v.line }), [3, 3, 4, 4, 5, 5])
  assert_eq(violations.map(fn(v) { v.dependency.classifier }), [
    "", "tests", "", "tests", "", "tests",
  ])
  for violation in violations {
    assert_eq(violation.dependency.artifact_id, "legacy")
    assert_eq(violation.dependency.version, "1.5")
    assert_eq(violation.dependency.version_source, "direct:demo:app:1")
  }
  let allowed =
    #|require-version demo:core 2.0
    #|require-managed demo:core
    #|require-version demo:legacy 1.5
    #|deny-version demo:legacy 1.6
    #|deny demo:absent
  assert_eq(@pomcheck.check_rules(root, catalog, allowed).length(), 0)
}

///|
test "rule versions compare exact strings rather than Maven range or numerical order" {
  let root = analysis_pom(
    "demo:app:1",
    "<dependencies>\{analysis_dep("lib", "2.10")}</dependencies>",
  )
  assert_eq(
    @pomcheck.check_rules(root, {}, "require-version demo:lib 2.10").length(),
    0,
  )
  let different = @pomcheck.check_rules(
    root,
    {},
    "require-version demo:lib 2.1",
  )
  assert_eq(different.length(), 1)
  assert_eq(different[0].rule_value, "2.1")
  assert_eq(different[0].dependency.version, "2.10")
  assert_eq(
    @pomcheck.check_rules(root, {}, "require-version demo:lib [2,3)").length(),
    1,
  )
}

///|
test "invalid policy syntax, unknown rules, contradictions, or bad POM fail closed" {
  let root = analysis_pom(
    "demo:app:1",
    "<dependencies>\{analysis_dep("lib", "2")}</dependencies>",
  )
  for
    policy in [
      "", "# only comment", "deny demo", "deny demo:lib 2", "unknown demo:lib", "require-version demo:lib",
      "deny demo:lib\ndeny demo:lib", "require-version demo:lib 1\nrequire-version demo:lib 2",
      "deny demo:*", "deny :lib",
    ] {
    let result = Some(@pomcheck.check_rules(root, {}, policy)) catch {
      _ => None
    }
    assert_true(result is None)
  }
  let bad = Some(@pomcheck.check_rules("<project>", {}, "deny demo:lib")) catch {
    _ => None
  }
  assert_true(bad is None)
  let unresolved = analysis_pom(
    "demo:app:1",
    "<dependencies>\{analysis_dep("lib", "")}</dependencies>",
  )
  let failed = Some(@pomcheck.check_rules(unresolved, {}, "deny demo:lib")) catch {
    _ => None
  }
  assert_true(failed is None)
}
