import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  double at(double offset, double view, double image,
          {double lead = 0, double trail = 0}) =>
      CanvasModel.clampOffset(offset, view, image, lead: lead, trail: trail);

  test('a picture with room to spare stays centred', () {
    expect(at(400, 970, 672, lead: 124, trail: 48), 149);
    expect(at(-500, 970, 672), 149);
  });

  test('a zoomed picture never leaves empty space', () {
    expect(at(50, 970, 2000), 0);
    expect(at(-5000, 970, 2000), -1030);
    expect(at(-300, 970, 2000), -300);
  });

  test('a picture that fits beside the open panel is never under it', () {
    // Centred it would start at 110, under the panel's 124.
    expect(at(0, 970, 750, lead: 124, trail: 48), 124);
    expect(at(0, 970, 750, trail: 48), 110);
  });

  test('what the panel and strips cover can be moved clear of them', () {
    expect(at(500, 970, 2000, lead: 124, trail: 48), 124);
    expect(at(-5000, 970, 2000, lead: 124, trail: 48), -1078);
  });

  test('a picture that just fills the height can lift above the bottom strip',
      () {
    expect(at(0, 436, 436, trail: 44), 0);
    expect(at(-200, 436, 436, trail: 44), -44);
  });
}
