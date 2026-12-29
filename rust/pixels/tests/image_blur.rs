use loom_pixels::box_blur;

#[test]
fn edge_extend_single_pass_matches_clamped_corner_average() {
    let width = 2;
    let height = 2;
    let bytes_per_row = 8;
    let mut pixels: [u8; 16] = [
        90, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0,
    ];
    box_blur(&mut pixels, width, height, bytes_per_row, 3, 1);
    assert_eq!(pixels[0], 40);
    assert_eq!(pixels[4], 20);
    assert_eq!(pixels[8], 20);
    assert_eq!(pixels[12], 10);
}
