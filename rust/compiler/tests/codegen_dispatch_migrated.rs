#![forbid(unsafe_code)]

use loom_compiler::libraries::Libraries;
use loom_compiler::{CompileError, Compiled, Node, NodeKind, Options, PropKey, Trust, compile};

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

fn first_child(source: &str, kind: NodeKind) -> Node {
    compiled(source)
        .unwrap_or_else(|error| panic!("{source}: {error}"))
        .document.nodes.into_iter()
        .find(|node| node.kind == kind)
        .unwrap_or_else(|| panic!("missing {kind:?} in {source}"))
}

fn error_message(source: &str) -> String {
    compiled(source).err().unwrap_or_else(|| panic!("expected a compile error: {source}")).message
}

#[test]
fn on_change_with_and_without_of_label_dispatch_distinctly() {
    let of_node = first_child(r#"state value = 0
state hits = 0
Text("x").onChange(of: value) { hits += 1 }"#, NodeKind::Text);
    assert!(of_node.props.iter().any(|prop| prop.key == PropKey::ChangeOf));
    assert!(of_node.props.iter().any(|prop| prop.key == PropKey::OnChangeOf));
    assert!(!of_node.props.iter().any(|prop| prop.key == PropKey::OnChange));

    let plain_node = first_child(r#"state value = ""
state hits = 0
TextField(text: $value).onChange { hits += 1 }"#, NodeKind::TextField);
    assert!(plain_node.props.iter().any(|prop| prop.key == PropKey::OnChange));
    assert!(!plain_node.props.iter().any(|prop| prop.key == PropKey::ChangeOf));
    assert!(!plain_node.props.iter().any(|prop| prop.key == PropKey::OnChangeOf));

    assert_eq!(error_message("state a = 0\nText(\"x\").onChange(of: a)"),
        ".onChange(of: value) { … } takes one value and one action block, which reads newValue and oldValue");
}

#[test]
fn list_and_scroll_view_axes() {
    for (view, vertical, horizontal) in [("List", NodeKind::List, NodeKind::Hlist), ("ScrollView", NodeKind::Scroll, NodeKind::Hscroll)] {
        let _ = first_child(&format!("{view}(.horizontal) {{ Rect() }}"), horizontal);
        let _ = first_child(&format!("{view}(axis: \"vertical\") {{ Rect() }}"), vertical);
        let _ = first_child(&format!("{view}(axis: \"horizontal\") {{ Rect() }}"), horizontal);
        for argument in [".diagonal", "axis: 1", "axis: \"diagonal\""] {
            assert_eq!(error_message(&format!("{view}({argument}) {{ Rect() }}")),
                format!("{view} axis must be .horizontal or .vertical"));
        }
    }
    assert_eq!(error_message("ScrollView(reveal: 1) { Rect() }"), "reveal: needs ScrollView(.horizontal)");
}
