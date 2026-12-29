///|
pub(all) suberror PomError {
  Invalid(String)
}

///|
#derive(Eq, Debug, ToJson)
pub(all) struct ResolvedDependency {
  group_id : String
  artifact_id : String
  version : String
  version_source : String
  kind : String
  classifier : String
  scope : String
}

///|
priv struct Element {
  name : String
  ns : String?
  children : Array[Element]
  mut content : String
}

///|
fn from_name(name : @xml.XmlName) -> Element {
  { name: name.local_name, ns: name.namespace_uri, children: [], content: "", }
}

///|
fn check_namespace(ns : String?) -> Bool {
  ns is None || ns is Some("http://maven.apache.org/POM/4.0.0")
}

///|
fn read_document(xml : String) -> Element raise Error {
  if xml.length() > 2000000 {
    raise PomError::Invalid("POM exceeds size limit")
  }
  if xml.contains("<!DOCTYPE") {
    raise PomError::Invalid("DOCTYPE is not supported")
  }
  let reader = @xml.NamespaceReader::from_string(xml)
  let wrapper : Element = { name: "", ns: None, children: [], content: "", }
  let stack : Array[Element] = [wrapper]
  while true {
    match reader.read_event().kind {
      Start(e) => {
        if stack.length() > 100 {
          raise PomError::Invalid("POM exceeds depth limit")
        }
        let node = from_name(e.name)
        stack[stack.length() - 1].children.push(node)
        stack.push(node)
      }
      Empty(e) => stack[stack.length() - 1].children.push(from_name(e.name))
      End(_) => ignore(stack.pop())
      Text(s) | CData(s) => {
        let node = stack[stack.length() - 1]
        node.content = node.content + s
      }
      DocType(_) => raise PomError::Invalid("DOCTYPE is not supported")
      Eof => break
      _ => ()
    }
  }
  guard wrapper.children.length() == 1 else {
    raise PomError::Invalid("expected exactly one POM root")
  }
  let root = wrapper.children[0]
  guard root.name == "project" && check_namespace(root.ns) else {
    raise PomError::Invalid("expected Maven project root")
  }
  validate_singletons(root)
  if root.field("modelVersion") != "4.0.0" {
    raise PomError::Invalid("only modelVersion 4.0.0 is supported")
  }
  root
}

///|
fn Element::child(self : Element, name : String) -> Element? {
  for node in self.children {
    if node.name == name && node.ns == self.ns {
      return Some(node)
    }
  }
  None
}

///|
fn Element::field(self : Element, name : String) -> String {
  match self.child(name) {
    Some(node) => node.content.trim().to_owned()
    None => ""
  }
}

///|
fn Element::dependencies(self : Element) -> Array[Element] {
  match self.child("dependencies") {
    Some(node) =>
      node.children.filter(fn(child) {
        child.name == "dependency" && child.ns == self.ns
      })
    None => []
  }
}

///|
fn Element::require_unique(
  self : Element,
  names : Array[String],
) -> Unit raise PomError {
  let seen : Map[String, Bool] = Map([])
  for child in self.children {
    if child.ns == self.ns && names.contains(child.name) {
      if seen.contains(child.name) {
        raise PomError::Invalid("duplicate <\{child.name}> in <\{self.name}>")
      }
      seen[child.name] = true
    }
  }
}

///|
// Validate only the fields this inspector consumes; plugin configuration and
// other unsupported subtrees are deliberately not interpreted.
fn validate_singletons(project : Element) -> Unit raise PomError {
  project.require_unique([
    "modelVersion", "groupId", "artifactId", "version", "packaging", "parent", "properties",
    "dependencyManagement", "dependencies", "profiles",
  ])
  if project.child("parent") is Some(parent) {
    parent.require_unique(["groupId", "artifactId", "version"])
  }
  let fields = [
    "groupId", "artifactId", "version", "type", "classifier", "scope",
  ]
  if project.child("dependencyManagement") is Some(dm) {
    dm.require_unique(["dependencies"])
    for dependency in dm.dependencies() {
      dependency.require_unique(fields)
    }
  }
  for dependency in project.dependencies() {
    dependency.require_unique(fields)
  }
}

///|
fn default(value : String, fallback : String) -> String {
  if value == "" {
    fallback
  } else {
    value
  }
}

///|
fn interpolate(
  value : String,
  properties : Map[String, String],
  stack~ : Array[String] = [],
  steps~ : Array[Int32] = [0],
) -> String raise PomError {
  steps[0] += 1
  if steps[0] > 2048 {
    raise PomError::Invalid("property expansion work limit")
  }
  if stack.length() >= 32 {
    raise PomError::Invalid("property nesting limit")
  }
  let mut rest = value
  let mut out = ""
  for _ in 0..<128 {
    match rest.find("${") {
      None => {
        if out.length() + rest.length() > 1_000_000 {
          raise PomError::Invalid("interpolation exceeds limit")
        }
        return out + rest
      }
      Some(start) => {
        let tail = rest[start + 2:].to_owned()
        guard tail.find("}") is Some(end) else {
          raise PomError::Invalid("unclosed property in \{value}")
        }
        let key = tail[:end].to_owned()
        if stack.contains(key) {
          raise PomError::Invalid("cyclic property: \{key}")
        }
        guard properties.get(key) is Some(raw) else {
          raise PomError::Invalid("missing property: \{key}")
        }
        let next_stack = stack.copy()
        next_stack.push(key)
        out = out +
          rest[:start].to_owned() +
          interpolate(raw, properties, stack=next_stack, steps~)
        if out.length() > 1000000 {
          raise PomError::Invalid("interpolation exceeds limit")
        }
        rest = tail[end + 1:].to_owned()
      }
    }
  }
  raise PomError::Invalid("too many property expressions")
}

///|
fn raw_project_fields(project : Element) -> (String, String, String) {
  let inherited_group = match project.child("parent") {
    Some(p) => p.field("groupId")
    None => ""
  }
  let inherited_version = match project.child("parent") {
    Some(p) => p.field("version")
    None => ""
  }
  (
    default(project.field("groupId"), inherited_group),
    project.field("artifactId"),
    default(project.field("version"), inherited_version),
  )
}

///|
fn inherit_properties(
  lineage : Array[Element],
  project : Element,
) -> Map[String, String] {
  let properties : Map[String, String] = Map([])
  for node in lineage {
    match node.child("properties") {
      Some(props) =>
        for child in props.children {
          if child.ns == node.ns {
            properties[child.name] = child.content.trim().to_owned()
          }
        }
      None => ()
    }
  }
  let (g, a, v) = raw_project_fields(project)
  for (f, x) in [("groupId", g), ("artifactId", a), ("version", v)] {
    properties["project." + f] = x
    properties["pom." + f] = x
  }
  properties
}

///|
fn gav(g : String, a : String, v : String) -> String raise PomError {
  if g == "" ||
    a == "" ||
    v == "" ||
    g.contains(":") ||
    a.contains(":") ||
    v.contains(":") {
    raise PomError::Invalid("invalid or incomplete GAV")
  }
  "\{g}:\{a}:\{v}"
}

///|
fn validate_catalog_key(key : String) -> Unit raise PomError {
  let parts = key.split(":").map(fn(part) { part.to_owned() }).collect()
  if parts.length() != 3 {
    raise PomError::Invalid("invalid supplied POM GAV: \{key}")
  }
  for part in parts {
    if part == "" || part.trim().to_owned() != part {
      raise PomError::Invalid("invalid supplied POM GAV: \{key}")
    }
  }
}

///|
fn project_id(
  project : Element,
  properties : Map[String, String],
) -> String raise PomError {
  let (g, a, v) = raw_project_fields(project)
  gav(
    interpolate(g, properties),
    interpolate(a, properties),
    interpolate(v, properties),
  )
}

///|
fn require_supplied(
  id : String,
  supplied : Map[String, String],
) -> Element raise Error {
  guard supplied.get(id) is Some(xml) else {
    raise PomError::Invalid("missing supplied POM: \{id}")
  }
  let p = read_document(xml)
  let actual = project_id(p, inherit_properties([p], p))
  if id != actual {
    raise PomError::Invalid(
      "catalog identity mismatch: expected \{id}, got \{actual}",
    )
  }
  p
}

///|
fn collect_lineage(
  project : Element,
  supplied : Map[String, String],
  visited : Array[String],
) -> Array[Element] raise Error {
  if visited.length() >= 16 {
    raise PomError::Invalid("parent nesting limit")
  }
  let props = inherit_properties([project], project)
  let id = project_id(project, props)
  if visited.contains(id) {
    raise PomError::Invalid("cyclic parent POM: \{id}")
  }
  if project.child("profiles") is Some(_) {
    raise PomError::Invalid(
      "profiles are unsupported; supply a profile-free POM",
    )
  }
  match project.child("parent") {
    None => [project]
    Some(p) => {
      let parent_id = gav(
        interpolate(p.field("groupId"), props),
        interpolate(p.field("artifactId"), props),
        interpolate(p.field("version"), props),
      )
      let next = visited.copy()
      next.push(id)
      let parent = require_supplied(parent_id, supplied)
      if parent.field("packaging") != "pom" {
        raise PomError::Invalid(
          "parent POM requires packaging=pom: \{parent_id}",
        )
      }
      let parents = collect_lineage(parent, supplied, next)
      parents.push(project)
      parents
    }
  }
}

///|
fn dep_key(dep : ResolvedDependency) -> String {
  "\{dep.group_id}:\{dep.artifact_id}:\{dep.kind}:\{dep.classifier}"
}

///|
fn declared(
  dep : Element,
  props : Map[String, String],
  source : String,
) -> ResolvedDependency raise PomError {
  let record : ResolvedDependency = {
    group_id: interpolate(dep.field("groupId"), props),
    artifact_id: interpolate(dep.field("artifactId"), props),
    version: interpolate(dep.field("version"), props),
    version_source: source,
    kind: default(interpolate(dep.field("type"), props), "jar"),
    classifier: interpolate(dep.field("classifier"), props),
    scope: interpolate(dep.field("scope"), props),
  }
  if record.group_id == "" || record.artifact_id == "" {
    raise PomError::Invalid("dependency has missing groupId/artifactId")
  }
  for
    field in [
      record.group_id,
      record.artifact_id,
      record.kind,
      record.classifier,
    ] {
    if field.contains(":") {
      raise PomError::Invalid("unexpected colon in dependency identity")
    }
  }
  record
}

///|
/// Type and classifier already form part of the key. Inherit the optional
/// version/scope without losing the provenance of that version.
fn merge_declaration(
  child : ResolvedDependency,
  parent : ResolvedDependency?,
) -> ResolvedDependency {
  match parent {
    None => child
    Some(base) =>
      {
        ..child,
        version: default(child.version, base.version),
        version_source: if child.version == "" {
          base.version_source
        } else {
          child.version_source
        },
        scope: default(child.scope, base.scope),
      }
  }
}

///|
priv struct Effective {
  management : Map[String, ResolvedDependency]
  direct : Array[ResolvedDependency]
}

///|
fn effective(
  project : Element,
  supplied : Map[String, String],
  active : Array[String],
  include_direct : Bool,
  budget : Array[Int32],
) -> Effective raise Error {
  budget[0] += 1
  if budget[0] > 128 {
    raise PomError::Invalid("BOM resolution work limit")
  }
  if active.length() >= 16 {
    raise PomError::Invalid("BOM nesting limit")
  }
  let lineage = collect_lineage(project, supplied, [])
  let props = inherit_properties(lineage, project)
  let id = project_id(project, props)
  if active.contains(id) {
    raise PomError::Invalid("cyclic BOM: \{id}")
  }
  let next = active.copy()
  next.push(id)
  let management : Map[String, ResolvedDependency] = Map([])
  let definitions : Map[String, ResolvedDependency] = Map([])
  let order : Array[String] = []
  let direct_definitions : Map[String, ResolvedDependency] = Map([])
  let direct_order : Array[String] = []
  for ancestor in lineage {
    // The declaring POM's identity was validated in its own property context.
    // Child overrides affect inherited dependency values, not the source GAV.
    let owner = project_id(ancestor, inherit_properties([ancestor], ancestor))
    let seen_management : Map[String, Bool] = Map([])
    let seen_direct : Map[String, Bool] = Map([])
    match ancestor.child("dependencyManagement") {
      Some(dm) =>
        for item in dm.dependencies() {
          let rec = declared(item, props, "managed:" + owner)
          let key = dep_key(rec)
          if seen_management.contains(key) {
            raise PomError::Invalid(
              "duplicate managed declaration in a POM: \{key}",
            )
          }
          seen_management[key] = true
          if !definitions.contains(key) {
            order.push(key)
          }
          definitions[key] = merge_declaration(rec, definitions.get(key))
        }
      None => ()
    }
    if include_direct {
      for item in ancestor.dependencies() {
        let rec = declared(item, props, "direct:" + owner)
        if rec.scope == "import" {
          raise PomError::Invalid(
            "import scope is only valid in dependencyManagement",
          )
        }
        let key = dep_key(rec)
        if seen_direct.contains(key) {
          raise PomError::Invalid("duplicate dependency in a POM: \{key}")
        }
        seen_direct[key] = true
        if !direct_definitions.contains(key) {
          direct_order.push(key)
        }
        direct_definitions[key] = merge_declaration(
          rec,
          direct_definitions.get(key),
        )
      }
    }
  }
  // Local and inherited explicit management are established before imports.
  // The first imported BOM wins for a coordinate not explicitly managed.
  let imports : Array[ResolvedDependency] = []
  for key in order {
    let rec = definitions[key]
    if rec.scope == "import" {
      if rec.version == "" {
        raise PomError::Invalid("imported BOM version missing: \{key}")
      }
      guard rec.kind == "pom" else {
        raise PomError::Invalid("import scope requires type=pom")
      }
      imports.push(rec)
    } else {
      management[key] = rec
    }
  }
  for bom in imports {
    let bid = gav(bom.group_id, bom.artifact_id, bom.version)
    let doc = require_supplied(bid, supplied)
    guard doc.field("packaging") == "pom" || doc.field("packaging") == "" else {
      raise PomError::Invalid("imported POM has incompatible packaging: \{bid}")
    }
    let imported = effective(doc, supplied, next, false, budget)
    for key, managed in imported.management {
      if !management.contains(key) {
        management[key] = managed
      }
    }
  }
  let output : Array[ResolvedDependency] = []
  for key in direct_order {
    let rec = direct_definitions[key]
    let managed = management.get(key)
    let version = if rec.version != "" {
      rec.version
    } else {
      match managed {
        Some(m) if m.version != "" => m.version
        _ =>
          raise PomError::Invalid(
            "unresolved direct dependency version: \{key}",
          )
      }
    }
    let source = if rec.version != "" {
      rec.version_source
    } else {
      match managed {
        Some(m) => m.version_source
        None =>
          raise PomError::Invalid("unresolved direct dependency source: \{key}")
      }
    }
    let scope = if rec.scope != "" {
      rec.scope
    } else {
      match managed {
        Some(m) => default(m.scope, "compile")
        None => "compile"
      }
    }
    output.push({ ..rec, version, version_source: source, scope, })
  }
  { management, direct: output, }
}

///|
fn validated_root(
  root_xml : String,
  supplied : Map[String, String],
) -> Element raise Error {
  if supplied.length() > 128 {
    raise PomError::Invalid("too many supplied POMs")
  }
  let mut size = root_xml.length().to_int64()
  for key, xml in supplied {
    validate_catalog_key(key)
    size += xml.length().to_int64()
    if size > 8_000_000L {
      raise PomError::Invalid("combined POM text exceeds input budget")
    }
  }
  read_document(root_xml)
}

///|
/// Offline, in-memory inspector for profile-free, Maven 4.0.0
/// POMs. The caller supplies every parent/BOM as a GAV -> XML map.
/// No file access, project code execution, or network occurs here.
pub fn resolve_project(
  root_xml : String,
  supplied : Map[String, String],
) -> Array[ResolvedDependency] raise Error {
  let project = validated_root(root_xml, supplied)
  effective(project, supplied, [], true, [0]).direct
}
