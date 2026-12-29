#![forbid(unsafe_code)]

use loom_compiler::libraries::Libraries;
use loom_compiler::{CompileError, Compiled, Options, Prelude, Trust, compile};

fn compiled(source: &str, prelude: Option<&Prelude>) -> Result<Compiled, CompileError> {
    let libraries = Libraries::standard();
    compile(
        source,
        &Options {
            trust: Trust::App,
            prelude,
            libraries: &libraries,
            resolver: None,
            source_id: None,
            lints: false,
            pixels: false,
        },
    )
}

const ROW_PRELUDE: &str = r#"type KitRow { kind: string, id: string, title: string?, on: bool?, value: any?, hidden: bool? }
component Rows(rows: [KitRow]) {
    VStack(spacing: 0) {
        inline for r, i in rows {
            if r.hidden != true {
                if any(slice(rows, 0, i), x => x.hidden != true) { Divider() }
                if r.kind == "switch" {
                    if r.value == nil { Toggle(value: r.on ?? false).id(r.id) } else { BoundSwitch(value: r.value, id: r.id) }
                } else if r.kind == "text" {
                    Text(r.title).id(r.id)
                } else {
                    slot row(r) { }
                }
            }
        }
    }
}
component BoundSwitch(value, id) { HStack { Toggle(value: value) }.onTap { value = !value }.id(id) }"#;

#[test]
fn descriptions_are_type_checked() {
    let prelude = Prelude::parse(ROW_PRELUDE).unwrap();
    for (source, message) in [
        (r#"Rows(rows: [["kind": "text", "id": "a", "tittle": "A"]])"#, "unknown field tittle on KitRow"),
        (r#"Rows(rows: [["kind": "text", "title": "A"]])"#, "missing field id on KitRow"),
    ] {
        let error = compiled(source, Some(&prelude)).err().expect("expected a compilation error");
        assert!(error.to_string().contains(message), "{error}");
    }
}

#[test]
fn inline_for_needs_a_list_literal_with_component_prelude() {
    let prelude = Prelude::parse(ROW_PRELUDE).unwrap();
    let source = r#"state rows = [["kind": "text", "id": "a", "title": "A"]]
Rows(rows: rows)"#;
    let error = compiled(source, Some(&prelude)).err().expect("expected a compilation error");
    assert!(error.to_string().contains("inline for repeats a list literal"), "{error}");
}

#[test]
fn the_same_name_with_another_type() {
    let source = r#"enum Size { small, large }
enum Shade { small, dark }
type Box { size: Size }
type Paint { size: Shade }
component Shown(value) { VStack { Text(value.size == .small ? "a" : "b") Text("c") Text("d") Text(value.size == .large ? "e" : "f") } }
state boxes: [Box] = []
state paints: [Paint] = []
VStack { for item in boxes { Shown(item) } for item in paints { Shown(item) } }"#;
    let error = compiled(source, None).err().expect("expected a compilation error");
    assert!(error.to_string().contains("large"), "{error}");
    assert!(compiled(&source.replace("small, dark", "small, large"), None).is_ok());
}
