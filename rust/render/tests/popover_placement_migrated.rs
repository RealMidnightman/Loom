#![forbid(unsafe_code)]

use loom_compiler::{Options, compile_with_source_map, libraries::Libraries};
use loom_runtime::{
    binary::DecodeProfile,
    controls::{Point, popover::{Edge, Placement}},
    document::decode,
    model::{Frame, Trust},
    session::Session,
};

fn plan_bytes() -> Vec<u8> {
    let source = include_str!("../../../Sources/LoomLayoutPlans/Plans/FloatingLayout.loom");
    let (compiled, _) = compile_with_source_map(source, &Options {
        trust: loom_compiler::Trust::App,
        prelude: None,
        libraries: &Libraries::standard(),
        resolver: None,
        source_id: Some("FloatingLayout"),
        lints: false,
        pixels: false,
    }, None, false).unwrap();
    compiled.document.encoded().unwrap()
}

fn rect(x: f64, y: f64, width: f64, height: f64) -> Frame {
    Frame { x, y, width, height }
}

fn place(session: &mut Session<'_>, size: Point, anchor: Frame, edge: Edge, arrow: bool) -> Option<Placement> {
    Placement::in_session(session, size, anchor, Point { x: 320., y: 240. }, edge, arrow, 10.).unwrap()
}

#[test]
fn the_popover_flips_to_the_side_with_room_and_points_at_its_anchor() {
    let bytes = plan_bytes();
    let mut session = Session::open(decode(&bytes, DecodeProfile::Bundled).unwrap(), Trust::App).unwrap();
    let size = Point { x: 112., y: 80. };

    let low = place(&mut session, size, rect(10., 200., 20., 20.), Edge::Below, true).unwrap();
    assert_eq!(low.body, rect(0., 112., 112., 80.));
    assert_eq!(low.side.name(), "above");
    assert_eq!((low.arrow.width, low.arrow.height), (16., 8.));
    assert_eq!(low.arrow_origin(), Point { x: 12., y: 80. });

    let corner = place(&mut session, size, rect(0., 200., 4., 20.), Edge::Below, true).unwrap();
    assert_eq!(corner.arrow_origin(), Point { x: 10., y: 80. }, "The arrow keeps clear of the rounded corner");

    let high = place(&mut session, size, rect(150., 10., 20., 20.), Edge::Above, true).unwrap();
    assert_eq!(high.side.name(), "below");
    assert_eq!(high.body.y, 38.);
    assert_eq!(high.arrow_origin(), Point { x: 48., y: -8. });

    let beside = place(&mut session, size, rect(150., 100., 20., 20.), Edge::Right, true).unwrap();
    assert_eq!(beside.body, rect(178., 70., 112., 80.));
    assert_eq!(beside.arrow_origin(), Point { x: -8., y: 32. });
}

#[test]
fn without_an_arrow_the_popover_touches_its_anchor() {
    let bytes = plan_bytes();
    let mut session = Session::open(decode(&bytes, DecodeProfile::Bundled).unwrap(), Trust::App).unwrap();
    let placement = place(&mut session, Point { x: 500., y: 200. }, rect(0., 0., 20., 20.), Edge::Left, false).unwrap();
    assert_eq!(placement.body, rect(20., 0., 300., 200.));
    assert_eq!((placement.arrow.width, placement.arrow.height), (0., 0.));
}

#[test]
fn the_popover_is_refused_without_an_anchor_or_room() {
    let bytes = plan_bytes();
    let mut session = Session::open(decode(&bytes, DecodeProfile::Bundled).unwrap(), Trust::App).unwrap();
    let size = Point { x: 112., y: 80. };
    assert!(place(&mut session, size, rect(10., 10., 0., 20.), Edge::Below, true).is_none());
    assert!(place(&mut session, size, rect(0., 5., 320., 230.), Edge::Below, true).is_none());
    assert!(place(&mut session, Point { x: 1., y: 80. }, rect(10., 10., 20., 20.), Edge::Below, true).is_none());
}
