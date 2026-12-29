///|
/// A deterministic difference between two effective dependency-management
/// snapshots. An absent side is represented by None; management entries
/// without a version keep an empty version and empty version_source.
#derive(Eq, Debug, ToJson)
pub(all) struct ManagementChange {
  change : String
  group_id : String
  artifact_id : String
  kind : String
  classifier : String
  before : ResolvedDependency?
  after : ResolvedDependency?
}

///|
// Maven management identity is G:A:type:classifier. MoonBit's standard
// String comparison may be shortlex; use lexical code-unit ordering here so
// reports are human-sortable and identical across both build targets.
fn lexical_key_compare(a : String, b : String) -> Int32 {
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  for i in 0..<n {
    let x = a.code_unit_at(i)
    let y = b.code_unit_at(i)
    if x < y {
      return -1
    }
    if x > y {
      return 1
    }
  }
  a.length().compare(b.length())
}

///|
/// Return effective dependency-management entries from an explicitly
/// declared packaging=pom BOM. Import declarations are not themselves
/// entries. Does not resolve or enumerate direct/transitive dependencies.
/// Entries are sorted by G:A:type:classifier.
pub fn resolve_management(
  root_xml : String,
  supplied : Map[String, String],
) -> Array[ResolvedDependency] raise Error {
  let project = validated_root(root_xml, supplied)
  guard project.field("packaging") == "pom" else {
    raise PomError::Invalid("BOM root requires packaging=pom")
  }
  let model = effective(project, supplied, [], false, [0])
  let result : Array[ResolvedDependency] = []
  for _, value in model.management {
    result.push(
      if value.version == "" {
        { ..value, version_source: "", }
      } else {
        value
      },
    )
  }
  result.sort_by(fn(a, b) { lexical_key_compare(dep_key(a), dep_key(b)) })
  result
}

///|
fn make_change(
  change : String,
  key_fields : ResolvedDependency,
  before : ResolvedDependency?,
  after : ResolvedDependency?,
) -> ManagementChange {
  {
    change,
    group_id: key_fields.group_id,
    artifact_id: key_fields.artifact_id,
    kind: key_fields.kind,
    classifier: key_fields.classifier,
    before,
    after,
  }
}

///|
/// Compare effective management from two independently supplied BOM
/// snapshots. Added/removed identities and changed version/scope are
/// reported; a source-only change is deliberately not a version change.
/// Versions are compared as exact strings, not ordered Maven versions.
pub fn diff_boms(
  old_xml : String,
  old_supplied : Map[String, String],
  new_xml : String,
  new_supplied : Map[String, String],
) -> Array[ManagementChange] raise Error {
  let before : Map[String, ResolvedDependency] = Map([])
  let after : Map[String, ResolvedDependency] = Map([])
  let keys : Array[String] = []
  for value in resolve_management(old_xml, old_supplied) {
    let key = dep_key(value)
    before[key] = value
    keys.push(key)
  }
  for value in resolve_management(new_xml, new_supplied) {
    let key = dep_key(value)
    after[key] = value
    if !before.contains(key) {
      keys.push(key)
    }
  }
  keys.sort_by(lexical_key_compare)
  let result : Array[ManagementChange] = []
  for key in keys {
    match (before.get(key), after.get(key)) {
      (None, Some(a)) => result.push(make_change("added", a, None, Some(a)))
      (Some(b), None) => result.push(make_change("removed", b, Some(b), None))
      (Some(b), Some(a)) if b.version != a.version || b.scope != a.scope =>
        result.push(make_change("changed", a, Some(b), Some(a)))
      _ => ()
    }
  }
  result
}
