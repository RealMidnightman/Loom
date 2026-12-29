#![forbid(unsafe_code)]

use loom_code_editor::{NsRange, SyntaxKind as Kind, SyntaxToken, syntax_pages};
use loom_compiler::{CompileError, Compiled, Options, Trust, compile, diagnostic_ranges};
use loom_compiler::language::component_headers;
use loom_compiler::libraries::Libraries;
use loom_text_tools::is_word_scalar;

fn tokens(source: &str) -> Vec<SyntaxToken> {
    let (pages, _) = syntax_pages(source, false);
    pages.into_iter().next().map(|page| page.tokens).unwrap_or_default()
}

fn compiled(source: &str, trust: Trust) -> Result<Compiled, CompileError> {
    compile(source, &Options {
        trust,
        prelude: None,
        libraries: &Libraries::standard(),
        resolver: None,
        source_id: None,
        lints: false,
        pixels: false,
    })
}

fn units(s: &str) -> usize {
    s.encode_utf16().count()
}

fn last_range(source: &str, text: &str) -> std::ops::Range<usize> {
    let start = units(&source[..source.rfind(text).unwrap()]);
    start..start + units(text)
}

#[test]
fn string_token_kinds_keep_escapes_and_literal_interpolation_markers() {
    let cases = [
        (r#""🌙 é \\(name)""#, Kind::String),
        (r#""🌙 \(name)""#, Kind::Interpolation),
        ("\"a\u{1}b\"", Kind::Interpolation),
        ("\"a\u{1}name\u{2}b\"", Kind::Interpolation),
        ("\"a\u{2}b\"", Kind::String),
        ("\"\"\"a\u{1}name\u{2}b\"\"\"", Kind::String),
        ("50%", Kind::String),
    ];
    for (source, kind) in cases {
        let tokens = tokens(source);
        assert_eq!(tokens.iter().map(|t| t.kind).collect::<Vec<_>>(), [kind], "{source:?}");
        assert_eq!(tokens.iter().map(|t| t.range).collect::<Vec<_>>(), [NsRange::new(0, units(source))], "{source:?}");
    }
}

#[test]
fn combining_mark_right_after_an_interpolation_keeps_the_string_closed() {
    assert!(compiled("VStack { Text(\"\\(1)\u{301}\") }", Trust::App).is_ok());
}

#[test]
fn unfinished_block_comment_consumes_its_final_grapheme() {
    let prefix = r#"Text("draft") "#;
    let expected = compiled(prefix, Trust::App).unwrap().document.encoded().unwrap();
    for tail in ["/*", "/*x", "/*note 1", "/*}", "/**", "/*👩🏽‍💻", "/*e\u{301}", "/*\r\n"] {
        let source = format!("{prefix}{tail}");
        let comment = *tokens(&source).last().unwrap();
        assert_eq!(comment.kind, Kind::Comment, "{tail:?}");
        assert_eq!(comment.range, NsRange::new(units(prefix), units(tail)), "{tail:?}");
        assert_eq!(compiled(&source, Trust::App).unwrap().document.encoded().unwrap(), expected, "{tail:?}");
    }
}

#[test]
fn components_edge_cases() {
    let source = r#"component BackToBack(x) component Second(y = 1)
component _LeadingUnderscore(a: String = "x,y")
component 1Invalid(a)
mycomponent Prefixed(p)
component Café1(ok)
component UnclosedAtEOF(a, b"#;
    assert_eq!(component_headers(source, is_word_scalar), [
        ("BackToBack", vec!["x"]),
        ("Second", vec!["y"]),
        ("_LeadingUnderscore", vec!["a", "y\""]),
        ("Prefixed", vec!["p"]),
        ("Café1", vec!["ok"]),
        ("UnclosedAtEOF", vec![]),
    ]);
    assert_eq!(component_headers("component\nmycomponent Prefixed(p)", is_word_scalar), [("mycomponent", vec![])]);
    assert_eq!(component_headers("component Span(a, b\ncomponent Inner(x)", is_word_scalar), [("Span", vec!["a", "b\ncomponent Inner(x"])]);
    assert_eq!(component_headers("", is_word_scalar), []);
    assert_eq!(component_headers("Text(\"component\")", is_word_scalar), []);
    assert_eq!(component_headers("component\tTabbed\t(\ta\t=\t1\t)", is_word_scalar), [("Tabbed", vec!["a"])]);
    assert_eq!(component_headers("component NextLine\n\n(a, b)", is_word_scalar), [("NextLine", vec!["a", "b"])]);
    assert_eq!(component_headers("component LeadingSep(=bar,:baz, :skip,===, = skip2)", is_word_scalar), [("LeadingSep", vec!["bar", "baz"])]);
    assert_eq!(component_headers("component Unclosed( component After", is_word_scalar), [("Unclosed", vec![]), ("After", vec![])]);
}

#[test]
fn components_skip_comments_and_strings() {
    let source = "// component Old(name)\n/* component Retired(old) */\ncomponent Chat(name) {\n    Text(\"Pick a component first\")\n    Text(\"\"\"\n    component Quoted(text)\n    \"\"\")\n}";
    assert_eq!(component_headers(source, is_word_scalar), [("Chat", vec!["name"])]);
}

#[test]
fn diagnostic_ranges_match_compiler_locations_across_line_endings() {
    let lines = ["VStack {", r#"  Text("👩🏽‍💻")"#, "  Text(unknownValue)", "}"];
    let mixed = format!("{}\n{}\r\n{}\n{}", lines[0], lines[1], lines[2], lines[3]);
    for source in [lines.join("\n"), lines.join("\r\n"), mixed] {
        let error = compiled(&source, Trust::User).err().unwrap();
        assert_eq!(error.line, 3);
        assert_eq!(error.column, 8);
        assert_eq!(diagnostic_ranges(&source, [(error.line, error.column)]), [last_range(&source, "unknownValue")]);
    }
    assert_eq!(diagnostic_ranges("one\r\ntwo", [(1, 99)]), [3..4]);
}

#[test]
fn range_computes_utf16_offsets_and_word_length() {
    let source = "VStack {\n  Text(\"😀\", value123)\n}";
    assert_eq!(diagnostic_ranges(source, [(0, 1)]), [0..0]);
    assert_eq!(diagnostic_ranges(source, [(1, 1)]), [0..6]);
    assert_eq!(diagnostic_ranges(source, [(2, 3)]), [11..15]);
    assert_eq!(diagnostic_ranges(source, [(2, 13)]), [22..30]);
    assert_eq!(diagnostic_ranges(source, [(2, 99)]), [31..32]);
}

#[test]
fn diagnostics_select_complete_identifiers_and_unexpected_graphemes() {
    let values = ["missing_total", "_total", "@total", "cafe\u{301}_3", "🤔", "👩🏽‍💻", "value123"];
    for value in values {
        let source = format!("VStack {{\r\n  Text(\"é👩🏽‍💻\"); Text({value})\r\n}}");
        let error = compiled(&source, Trust::App).err().unwrap();
        assert_eq!(error.line, 2);
        let expected = last_range(&source, value);
        assert_eq!(diagnostic_ranges(&source, [(error.line, error.column)]), [expected.clone()], "{value:?}");
        assert_eq!(diagnostic_ranges(&source, [(1, 1), (error.line, error.column)]), [0..6, expected], "{value:?}");
    }
}
