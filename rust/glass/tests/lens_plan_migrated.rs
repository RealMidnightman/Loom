use loom_glass::{Rect, lens_plan};

#[test]
fn progress_and_scale_are_clamped() {
    let frame = Rect::new(10., 20., 40., 30.);
    for (progress, expected) in [(1.4, 1.), (-0.2, 0.), (0.3, 0.3)] {
        let reading = lens_plan::input(frame, progress, 2.);
        assert!(reading.valid);
        assert_eq!(reading.progress, expected);
    }
    for (scale, expected) in [(0.5, 1.), (3., 3.)] {
        let reading = lens_plan::input(frame, 0., scale);
        assert!(reading.valid);
        assert_eq!(reading.scale, expected);
    }
}
