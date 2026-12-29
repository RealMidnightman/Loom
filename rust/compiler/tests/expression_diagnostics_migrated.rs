#![forbid(unsafe_code)]

use loom_compiler::libraries::Libraries;
use loom_compiler::{CompileError, Compiled, Options, Trust, compile};

fn compiled(source: &str) -> Result<Compiled, CompileError> {
    let libraries = Libraries::standard();
    compile(
        source,
        &Options {
            trust: Trust::App,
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
fn assigning_a_let_is_a_compile_error() {
    let source = r#"state x = 0
Text("a").onTap { let y = 1; y = 2 }"#;
    assert!(compiled(source).is_err(), "{source}");
}

#[test]
fn function_errors() {
    for source in [
        r#"func sum(a) = a
Text("")"#,
        r#"func f(a) = a
Text("\(f(1, 2))")"#,
        r#"func f(a) = a
func f(b) = b
Text("")"#,
        r#"func f(a) = zzz
Text("")"#,
    ] {
        assert!(compiled(source).is_err(), "{source}");
    }
}

#[test]
fn lambda_errors() {
    for source in [
        r#"Text(str(x => x))"#,
        r#"Text(str(map([1], (a, b, c) => a)))"#,
        r#"Text(str(map([1])))"#,
        r#"func map(x) = x
Text("")"#,
    ] {
        assert!(compiled(source).is_err(), "{source}");
    }
}

#[test]
fn action_function_in_expression_produces_expected_diagnostic() {
    let sync_source = r#"state n = 0
func bump() { n = n + 1 }
VStack {
    Text(str(bump()))
}"#;
    let async_source = r#"state n = 0
async func load() { n = 1 }
VStack {
    Text(str(load()))
}"#;
    for (source, message) in [(sync_source, "action function"), (async_source, "async")] {
        let error = compiled(source).err().expect("expected a compilation error");
        assert!(error.to_string().contains(message), "{error}");
    }
}
