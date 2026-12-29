#![forbid(unsafe_code)]

use loom_pixels::taps;

#[test]
fn underflow_leaves_only_the_center_tap() {
    for sigma in [0.0_f32, 0.01, 0.0101, 0.05, 0.06] {
        assert_eq!(taps(sigma), [0.0, 1.0], "sigma = {sigma}");
    }
}

#[test]
fn small_positive_neighbor_weight_keeps_its_tap() {
    let taps = taps(0.08);
    assert_eq!(taps.len(), 4);
    assert_eq!(taps[2], 1.0);
    assert!(taps[3] > 0.0);
    assert!(taps.iter().all(|value| value.is_finite()));
}
