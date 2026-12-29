#![forbid(unsafe_code)]
use loom_compiler::{Options, libraries::Libraries};
use loom_runtime::{
    binary::DecodeProfile,
    document::decode,
    model::{Trust, Value},
    session::{Event, Input, Session},
};

fn place(size: [f64; 2], anchor: [f64; 4], preferred: &str, gap: f64) -> [f64; 4] {
    let options = Options {
        trust: loom_compiler::Trust::App,
        prelude: None,
        libraries: &Libraries::standard(),
        resolver: None,
        source_id: None,
        lints: false,
        pixels: false,
    };
    let bytes = loom_compiler::compile(
        include_str!("../../../Sources/LoomLayoutPlans/Plans/FloatingLayout.loom"),
        &options,
    )
    .unwrap()
    .document
    .encoded()
    .unwrap();
    let document = decode(&bytes, DecodeProfile::Bundled).unwrap();
    let slot = document.slots.iter().position(|s| document.constants.string(s.name) == Some("plan")).unwrap();
    let mut session = Session::open(document, Trust::App).unwrap();
    let [width, height] = size;
    let [x, y, aw, ah] = anchor;
    let args = [320., 240., width, height, x, y, aw, ah].map(Input::Double);
    let args = [args.as_slice(), &[Input::Text(preferred), Input::Double(gap)]].concat();
    session.step_at(0., vec![Event::Handler("popover", &args)], false, false, false).unwrap();
    let values = session.values();
    let Value::Record(record) = session.state()[slot] else { panic!("no layout plan") };
    let (keys, fields) = values.record(record).unwrap();
    let body = keys.iter().position(|&key| values.string(key).unwrap() == "body").unwrap();
    let Value::List(body) = fields[body] else { panic!("no body frame") };
    let body: [Value; 4] = values.list(body).unwrap().try_into().unwrap();
    body.map(|value| values.double(value).filter(|v| v.is_finite()).unwrap())
}

#[test]
fn the_popover_flips_to_the_side_with_room_and_stays_in_the_window() {
    let size = [112., 80.];
    assert_eq!(place(size, [10., 200., 20., 20.], "below", 8.), [0., 112., 112., 80.]);
    assert_eq!(place(size, [150., 10., 20., 20.], "above", 8.), [104., 38., 112., 80.]);
    assert_eq!(place(size, [150., 100., 20., 20.], "right", 8.), [178., 70., 112., 80.]);
}

#[test]
fn without_a_gap_the_popover_touches_its_anchor() {
    assert_eq!(place([500., 200.], [0., 0., 20., 20.], "left", 0.), [20., 0., 300., 200.]);
}

#[test]
fn no_room_beside_the_anchor_leaves_no_height() {
    assert!(place([112., 80.], [0., 5., 320., 230.], "below", 8.)[3] < 2.);
}
