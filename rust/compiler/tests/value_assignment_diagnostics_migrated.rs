#![forbid(unsafe_code)]

use loom_compiler::libraries::Libraries;
use loom_compiler::{CompileError, Compiled, ModuleSource, Options, Trust, compile};

fn compiled(source: &str) -> Result<Compiled, CompileError> {
    compile(source, &Options {
        trust: Trust::App,
        prelude: None,
        libraries: &Libraries::standard(),
        resolver: None,
        source_id: None,
        lints: false,
        pixels: false,
    })
}

fn failure(source: &str) -> CompileError {
    compiled(source).err().unwrap_or_else(|| panic!("expected a compile error: {source}"))
}

fn diagnostic(source: &str) -> String {
    compiled(source).err().map_or_else(|| "compiled".into(), |e| e.to_string())
}

#[test]
fn syntax_error_in_action_func_body_names_the_target_grammar() {
    let error = failure(r#"state n = 0
state items = [["id": 1, "n": 1]]
func bump() {
    n += 1
    items[0].n == 1
}
Button("x") { bump() }"#);
    assert_eq!(error.line, 5);
    assert_eq!(error.message, "expected =, +=, -=, *=, .toggle(), .append(value) or .remove(at: index) after items[…].n");
}

#[test]
fn targets_deeper_than_one_index_and_one_field_name_the_grammar() {
    let deep = failure("state items = [[\"f\": [[\"g\": 1]]]]\nButton(\"x\") { items[0].f[0].g = 2 }");
    assert!(deep.message.contains("an assignment target is name, name.field, name[i] or name[i].field"), "{}", deep.message);
    let chain = failure("state rec = [\"a\": [\"b\": 1]]\nButton(\"x\") { rec.a.b = 2 }");
    assert!(chain.message.contains("assign the whole item"), "{}", chain.message);
    let unknown = failure("state items = [[\"tags\": []]]\nButton(\"x\") { items[0].tags.push(1) }");
    assert!(unknown.message.starts_with("unknown mutation .push(): items[…].tags takes"), "{}", unknown.message);
}

#[test]
fn compound_assignment_to_let_reports_let_error() {
    let error = failure(r#"Button("Go") {
    let x = 1
    x += 2
}"#).to_string();
    assert!(error.contains("x is a let; declare it with var to change it"), "{error}");
}

#[test]
fn an_unknown_method_of_a_value_is_not_taken_for_a_library() {
    let cases = [
        ("state name = \"Ann\"\nText(name.uppercased())", "2:6: unknown function uppercased on name"),
        ("state items = [1]\nVStack { for item in items { Text(item.formatted()) } }", "2:35: unknown function formatted on item"),
        ("component Row(title) { Text(title.capitalized()) }\nRow(title: \"a\")", "1:29: unknown function capitalized on title"),
        ("func shout(text) = text.uppercased()\nText(shout(\"a\"))", "1:20: unknown function uppercased on text"),
        ("state items = [1]\nButton(\"Send\") { emit(\"send\", items.joined(\",\")) }", "2:31: unknown function joined on items"),
    ];
    for (source, expected) in cases {
        let found = diagnostic(source);
        assert!(found.starts_with(expected), "{found}, expected {expected}");
    }
}

#[test]
fn an_unknown_method_of_a_field_is_reported_at_its_name() {
    let found = diagnostic("state user = [\"name\": \"Ann\"]\nText(user.name.uppercased())");
    assert!(found.starts_with("2:16: unknown function uppercased"), "{found}");
}

#[test]
fn a_function_of_the_document_is_named() {
    assert_eq!(diagnostic("state name = \"Ann\"\nfunc shout(text) = upper(text)\nText(name.shout())"),
        "3:6: unknown function shout on name; write shout(name)");
}

#[test]
fn methods_and_libraries_keep_working() {
    for source in [
        "state name = \"Ann\"\nText(name.upper().trim())",
        "state user = [\"tags\": [\"a\"]]\nText(user.tags.join(\", \"))",
        "import format\nstate format = 1\nText(format.bytes(1536))",
        "enum Tab { all, unread }\nText(Tab.from(\"all\") ?? \"\")",
    ] {
        assert_eq!(diagnostic(source), "compiled", "{source}");
    }
    assert_eq!(diagnostic("Text(format.bytes(1536))"), "1:6: add `import format` to use format.bytes");
}

#[test]
fn keys_named_like_list_members_are_checked() {
    for member in ["first", "last", "count", "isEmpty"] {
        let source = format!("state totals: [string: int] = [\"{member}\": 2]\nfunc shout(s: string) -> string = upper(s)\nText(shout(totals.{member}))");
        let error = failure(&source).to_string();
        assert!(error.contains("expected string, got int"), "{error}");
    }
}

#[test]
fn lists_and_strings_keep_their_member_types() {
    for member in ["names.count", "names.first", "title.count"] {
        let source = format!("state names: [string] = [\"Ada\"]\nstate title: string = \"Ada\"\nfunc shout(s: string) -> string = upper(s)\nText(shout({member}))");
        assert!(compiled(&source).is_err(), "{member}");
    }
}

#[test]
fn calling_a_module_function_that_is_not_pure_names_the_module() {
    let source = "import rules from \"./rules.loom\"\nstate out = 0\non run(v) {\n    out = rules.bump(v)\n}\nText(\"\")";
    let module = "func ok(v) = v\nfunc bump(v) {\n    if v > 0 {\n        return 1\n    }\n}";
    let resolver = |path: &str, _: Option<&str>| Ok(ModuleSource { id: path.into(), text: module.into() });
    let error = compile(source, &Options {
        trust: Trust::App,
        prelude: None,
        libraries: &Libraries::standard(),
        resolver: Some(&resolver),
        source_id: None,
        lints: false,
        pixels: false,
    }).err().expect("expected a compile error").to_string();
    assert!(error.contains("rules.bump is not a function rules exports"), "{error}");
    assert!(!error.contains("add `import"), "{error}");
}
