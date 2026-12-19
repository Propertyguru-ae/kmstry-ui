import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

const venueMarkerScale = 4.0;
const _size = 72.0;

/// Draw the glow entirely inside the bitmap. A Gaussian blur can still be
/// opaque at the square texture boundary, especially on light map tiles.
Future<Uint8List> renderVenuePhotoMarker(
  Uint8List bytes, {
  required Color ringColor,
  required Color glowColor,
  required Color badgeColor,
  required double heatWidth,
  int? activeCount,
}) async {
  const pixels = _size * venueMarkerScale;
  const center = Offset(_size / 2, _size / 2);
  const outerR = 25.0;
  const imageR = 22.5;
  const glowRadius = _size / 2 - 1;

  // Keep the source aspect ratio and centre-crop with BoxFit.cover.
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      final target = (imageR * 2 * venueMarkerScale).round();
      return width < height
          ? ui.TargetImageSize(width: target)
          : ui.TargetImageSize(height: target);
    },
  );
  late final ui.Image photo;
  try {
    photo = (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
  try {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(venueMarkerScale);
    canvas.drawCircle(
      center,
      glowRadius,
      Paint()
        ..shader = ui.Gradient.radial(
          center,
          glowRadius,
          [
            glowColor.withValues(alpha: 0.82),
            glowColor.withValues(alpha: 0.76),
            glowColor.withValues(alpha: 0.42),
            glowColor.withValues(alpha: 0.12),
            glowColor.withValues(alpha: 0),
          ],
          const [0, 25 / 35, 28 / 35, 32 / 35, 1],
        ),
    );
    // Çerçeve zemini (koyu).
    canvas.drawCircle(center, outerR, Paint()..color = const Color(0xFF0F172A));

    // Renkli parlak halka kenarı — glow'u nete bağlar, sınırı belirginleştirir.
    canvas.drawCircle(
      center,
      outerR - 0.75,
      Paint()
        ..color = glowColor.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );

    // Fotoğraf.
    final clipPath = Path()
      ..addOval(Rect.fromCircle(center: center, radius: imageR));
    canvas.save();
    canvas.clipPath(clipPath);
    paintImage(
      canvas: canvas,
      rect: Rect.fromCircle(center: center, radius: imageR),
      image: photo,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.high,
    );
    canvas.restore();

    // İnce beyaz iç kenar — fotoğrafı çerçeveden ayırır, daha temiz durur.
    canvas.drawCircle(
      center,
      imageR,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Aktivite ring'i (heat) — check-in yoğunluğuna göre.
    if ((ringColor.a * 255.0).round() > 0) {
      canvas.drawCircle(
        center,
        outerR,
        Paint()
          ..color = ringColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = heatWidth,
      );
    }

    // Canlı check-in rozeti (sağ üst) — mekanda şu an kaç kişi var.
    if (activeCount != null && activeCount > 0) {
      final badgeCenter = center.translate(17, -17);
      const badgeR = 9.0;
      canvas.drawCircle(
        badgeCenter,
        badgeR + 1.6,
        Paint()..color = const Color(0xFF06091A),
      );
      canvas.drawCircle(badgeCenter, badgeR, Paint()..color = badgeColor);
      final label = activeCount > 99 ? '99+' : '$activeCount';
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(
            color: Color(0xFF06121A),
            fontSize: 10,
            fontWeight: FontWeight.w800,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, badgeCenter - Offset(tp.width / 2, tp.height / 2));
      tp.dispose();
    }

    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(pixels.toInt(), pixels.toInt());
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw StateError('Marker PNG encoding failed');
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  } finally {
    photo.dispose();
  }
}
