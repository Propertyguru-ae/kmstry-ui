import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/features/venue/presentation/venue_photo_marker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final count in [null, 123]) {
    test(
      'photo pin has a round fading halo with transparent edges (count $count)',
      () async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(const Color(0xff384555), BlendMode.src);
        final picture = recorder.endRecording();
        final source = await picture.toImage(300, 180);
        final bytes = await source.toByteData(format: ui.ImageByteFormat.png);
        source.dispose();
        picture.dispose();

        final png = await renderVenuePhotoMarker(
          bytes!.buffer.asUint8List(),
          ringColor: count == null ? Colors.transparent : Colors.pink,
          glowColor: const Color(0xff1a9fe8),
          badgeColor: Colors.teal,
          heatWidth: count == null ? 0 : 5.5,
          activeCount: count,
        );
        final codec = await ui.instantiateImageCodec(png);
        final image = (await codec.getNextFrame()).image;
        final data = (await image.toByteData())!;
        final size = image.width;
        expect(size, 72 * venueMarkerScale);
        expect(image.height, size);
        image.dispose();
        codec.dispose();
        int alpha(int x, int y) => data.getUint8(4 * (size * y + x) + 3);
        final mid = size ~/ 2;
        for (var i = 0; i < size; i++) {
          expect(
            alpha(i, 0) + alpha(i, size - 1) + alpha(0, i) + alpha(size - 1, i),
            0,
          );
        }
        // A diagonal outside the circle must also be transparent.
        expect(alpha(mid + 104, mid + 104), 0);
        expect(alpha(mid, mid), 255);
        expect(alpha(mid + 112, mid), greaterThan(80));
        expect(alpha(mid + 112, mid), closeTo(alpha(mid + 79, mid + 79), 4));
        for (var i = mid + 112; i < size - 1; i++) {
          expect(alpha(i + 1, mid), lessThanOrEqualTo(alpha(i, mid) + 1));
        }
      },
    );
  }
}
