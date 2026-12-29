#![forbid(unsafe_code)]

use loom_compiler::libraries::Libraries;
use loom_compiler::{CompileError, Compiled, Options, compile};

fn compiled(source: &str) -> Result<Compiled, CompileError> {
    let libraries = Libraries::standard();
    compile(
        source,
        &Options {
            trust: loom_compiler::Trust::App,
            prelude: None,
            libraries: &libraries,
            resolver: None,
            source_id: None,
            lints: false,
            pixels: false,
        },
    )
}

#[test]
fn wrong_arguments_are_reported_on_their_own_line() {
    for (source, expected) in [
        (
            r#"VStack {
    Toggle(
        value: true,
        labl: "Sound"
    )
}"#,
            "4:9: unknown argument labl",
        ),
        (
            r#"component Row(title: string, value = "") { Text(title + value) }
Row(
    title: "Name",
    valu: "Ann"
)"#,
            "4:5: unknown parameter valu for Row",
        ),
        (
            r#"component Row(title: string, count: int) { Text(title + str(count)) }
Row(
    title: "Chats",
    count: "three"
)"#,
            "4:5: expected int, got string",
        ),
        (
            r#"Text("Name")
    .frame(
        width: 100,
        hieght: 20
    )"#,
            "4:9: unknown modifier argument .frame(hieght:)",
        ),
        (
            r#"Chart(
    type: .line,
    series: [],
    dualAxes: true
)"#,
            "4:5: unknown argument dualAxes",
        ),
        (
            r#"Physics(
    gravity: [0, 900],
    bound: true
) { Rect() }"#,
            "3:5: unknown Physics argument bound",
        ),
        (
            r#"Physics {
    Rect().body(
        .dynamic,
        frction: 0.2
    )
}"#,
            "4:9: unknown body argument frction",
        ),
        (
            r#"Scene3D(
    camera: .perspective(fov: 40),
    shadow: false
) { Light(.ambient) }"#,
            "3:5: unknown Scene3D argument shadow",
        ),
        (
            r##"pixels hero(
    palette: ["x": "#ff0000"],
    sise: [2, 1],
    data: "xx"
)
spritesheet walk(image: "hero", frame: [1, 1])
Sprite("walk")"##,
            "3:5: unknown pixels argument sise",
        ),
    ] {
        let found = compiled(source).err().unwrap().to_string();
        assert!(found.starts_with(expected), "{found}, expected {expected}");
    }
}

#[test]
fn missing_braces_are_reported_at_the_block_they_belong_to() {
    for (source, expected) in [
        (
            r#"component Row(title) {
    VStack {
        Text(title)
    }

component Card(title) {
    Text(title)
}

VStack { Row(title: "a"); Card(title: "b") }"#,
            "1:22: expected '}': this { is never closed",
        ),
        (
            r#"VStack {
    HStack {
        Text("a")
    Text("b")
}"#,
            "2:12: expected '}': this { is never closed",
        ),
        (
            r#"state n = 0
func add() {
    if n < 3 {
        n += 1
}
on reset() { n = 0 }
Button("Add") { add() }"#,
            "3:14: expected '}': this { is never closed",
        ),
        (
            r#"state n = 0
VStack {
    Button("Add") {
        n += 1
    Text("\(n)")
}"#,
            "3:19: expected '}': this { is never closed",
        ),
    ] {
        assert_eq!(compiled(source).err().unwrap().to_string(), expected);
    }
}

#[test]
fn unreadable_text_is_not_taken_for_a_missing_brace() {
    for (source, expected) in [
        ("Text(\"one\ntwo\")\nVStack {\n    Text(\"a\")\n    '\n}", "5:5: unexpected character '''"),
        ("VStack {\n    Text(\"One\") /* the title\n    Text(\"Two\")\n}", "2:17: unterminated comment"),
    ] {
        assert_eq!(compiled(source).err().unwrap().to_string(), expected);
    }
}

#[test]
fn surplus_braces_are_reported_where_they_are() {
    for (source, expected) in [
        (
            r#"component Row(title) {
    VStack {
        Text(title)
    }
    }
}
Row(title: "a")"#,
            "5:5: unexpected '}': every { is already closed",
        ),
        ("Text(\"a\")\n}", "2:1: unexpected '}': every { is already closed"),
    ] {
        assert_eq!(compiled(source).err().unwrap().to_string(), expected);
    }
}

#[test]
fn a_declaration_inside_a_block_is_named() {
    let place = "belongs at the top level of the document, outside views, components and actions";
    for (source, expected) in [
        (
            r#"component Counter() {
    state count = 0
    Text("\(count)")
}
Counter()"#,
            format!("2:5: state {place}"),
        ),
        ("VStack { func half(n) = n / 2; Text(\"a\") }", format!("1:10: func {place}")),
        ("on start() {\n    on stop() { }\n}\nText(\"a\")", format!("2:5: on {place}")),
    ] {
        assert_eq!(compiled(source).err().unwrap().to_string(), expected);
    }
}

#[test]
fn views_named_like_declarations_keep_working() {
    for source in [
        "component state(title) { Text(title) }\nVStack { state(title: \"a\"); Text(\"b\") }",
        "state on = true\nVStack { if on { Text(\"a\") }; Button(\"b\") { on = false } }",
    ] {
        assert!(compiled(source).is_ok());
    }
}

const CARD_WITH_SLOTS: &str = r#"component Card(title) {
    VStack {
        Text(title)
        slot row(title)
        slot footer { Text("End") }
    }
}
"#;

#[test]
fn a_missing_slot_is_reported_at_the_call() {
    let source = format!("{CARD_WITH_SLOTS}{}", r#"VStack {
    Card(title: "One") { slot row(name) { Text(name) } }
    Card(title: "Two") { slot footer { Text("Done") } }
}"#);
    assert_eq!(compiled(&source).err().unwrap().to_string(), "10:5: missing slot row for Card");
}

#[test]
fn wrong_slot_parameters_are_reported_at_the_slot() {
    let source = format!("{CARD_WITH_SLOTS}{}", r#"Card(title: "One") {
    slot footer { Text("Done") }
    slot row { Text("One") }
}"#);
    assert_eq!(compiled(&source).err().unwrap().to_string(), "10:5: slot row takes 1 parameters");
}

#[test]
fn an_unknown_slot_is_reported_at_the_slot() {
    let source = format!("{CARD_WITH_SLOTS}{}", r#"Card(title: "One") {
    slot row(name) { Text(name) }
    slot foter { Text("Done") }
}"#);
    assert_eq!(compiled(&source).err().unwrap().to_string(), "10:5: unknown slot foter for Card");
}

#[test]
fn a_missing_slot_of_an_imported_component_is_not_reported_in_the_module() {
    let libraries = Libraries::standard();
    let resolve = |path: &str, _: Option<&str>| {
        Ok(loom_compiler::ModuleSource { id: path.into(), text: CARD_WITH_SLOTS.into() })
    };
    let error = compile(
        r#"import ui from "./card.loom"
VStack {
    ui.Card(title: "One")
}"#,
        &Options {
            trust: loom_compiler::Trust::App,
            prelude: None,
            libraries: &libraries,
            resolver: Some(&resolve),
            source_id: None,
            lints: false,
            pixels: false,
        },
    )
    .err()
    .unwrap();
    assert_eq!(error.to_string(), "3:5: missing slot row for Card");
    assert!(error.file.is_none());
}
