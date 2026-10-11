import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/utils/shape_recognition.dart';

/// Hafif, deterministik bir "titreme" (jitter) — gerçek el çizimini taklit
/// eder ama testler arasında hep aynı sonucu verir (Random() kullanmaz).
double _jitter(int i, double amplitude) => amplitude * math.sin(i * 2.7);

List<Offset> _circlePoints({
  Offset center = const Offset(200, 200),
  double radius = 100,
  int n = 60,
}) {
  return [
    for (var i = 0; i <= n; i++)
      Offset(
        center.dx +
            (radius + _jitter(i, 2)) * math.cos(2 * math.pi * i / n),
        center.dy +
            (radius + _jitter(i, 2)) * math.sin(2 * math.pi * i / n),
      ),
  ];
}

List<Offset> _squarePoints({
  Offset topLeft = const Offset(100, 100),
  double side = 180,
  int perSide = 15,
}) {
  final corners = [
    topLeft,
    topLeft + Offset(side, 0),
    topLeft + Offset(side, side),
    topLeft + Offset(0, side),
    topLeft,
  ];
  final points = <Offset>[];
  for (var c = 0; c < 4; c++) {
    final a = corners[c];
    final b = corners[c + 1];
    for (var i = 0; i < perSide; i++) {
      final t = i / perSide;
      points.add(Offset.lerp(a, b, t)!);
    }
  }
  points.add(corners.first);
  return points;
}

List<Offset> _trianglePoints({
  Offset center = const Offset(200, 200),
  double radius = 120,
  int perSide = 20,
}) {
  final corners = [
    for (var i = 0; i < 3; i++)
      center +
          Offset(
            radius * math.cos(-math.pi / 2 + i * 2 * math.pi / 3),
            radius * math.sin(-math.pi / 2 + i * 2 * math.pi / 3),
          ),
  ];
  corners.add(corners.first);
  final points = <Offset>[];
  for (var c = 0; c < 3; c++) {
    final a = corners[c];
    final b = corners[c + 1];
    for (var i = 0; i < perSide; i++) {
      points.add(Offset.lerp(a, b, i / perSide)!);
    }
  }
  points.add(corners.first);
  return points;
}

List<Offset> _starPoints({
  Offset center = const Offset(200, 200),
  double outerRadius = 120,
  double innerRadius = 46,
  int perEdge = 8,
}) {
  final corners = <Offset>[];
  for (var i = 0; i < 10; i++) {
    final r = i.isEven ? outerRadius : innerRadius;
    final angle = -math.pi / 2 + i * math.pi / 5;
    corners.add(center + Offset(r * math.cos(angle), r * math.sin(angle)));
  }
  corners.add(corners.first);
  final points = <Offset>[];
  for (var c = 0; c < 10; c++) {
    final a = corners[c];
    final b = corners[c + 1];
    for (var i = 0; i < perEdge; i++) {
      points.add(Offset.lerp(a, b, i / perEdge)!);
    }
  }
  points.add(corners.first);
  return points;
}

/// [_squarePoints]'ten farklı olarak kenarlarda belirgin bir dalgalanma VE
/// köşelerde hafif yuvarlanma içerir — gerçek bir elin kareyi birebir aynı
/// noktalardan geçmeden, titreyerek çizmesini taklit eder. Eski (tek
/// epsilon'lu RDP köşe sayımına dayanan) algoritma bu tür girdilerde
/// kararsızdı: köşe sayısı neredeyse hiçbir zaman tam olarak 4 çıkmıyordu.
List<Offset> _wobblySquarePoints({
  Offset topLeft = const Offset(100, 100),
  double side = 180,
  int perSide = 14,
  double noiseAmp = 8,
}) {
  final corners = [
    topLeft,
    topLeft + Offset(side, 0),
    topLeft + Offset(side, side),
    topLeft + Offset(0, side),
    topLeft,
  ];
  final points = <Offset>[];
  for (var c = 0; c < 4; c++) {
    final a = corners[c];
    final b = corners[c + 1];
    final dir = b - a;
    final normal = Offset(-dir.dy, dir.dx) / dir.distance;
    for (var i = 0; i < perSide; i++) {
      final t = i / perSide;
      final wobble = noiseAmp * math.sin(t * math.pi * 3 + c) +
          _jitter(i + c * perSide, noiseAmp * 0.4);
      points.add(Offset.lerp(a, b, t)! + normal * wobble);
    }
  }
  points.add(corners.first);
  return points;
}

/// [_squarePoints]'in dar/uzun (kare olmayan) bir dikdörtgen varyantı,
/// kenar dalgalanmasıyla birlikte.
List<Offset> _wobblyRectanglePoints({
  Offset topLeft = const Offset(80, 140),
  double w = 260,
  double h = 130,
  int perSide = 16,
  double noiseAmp = 6,
}) {
  final corners = [
    topLeft,
    topLeft + Offset(w, 0),
    topLeft + Offset(w, h),
    topLeft + Offset(0, h),
    topLeft,
  ];
  final points = <Offset>[];
  for (var c = 0; c < 4; c++) {
    final a = corners[c];
    final b = corners[c + 1];
    final dir = b - a;
    final normal = Offset(-dir.dy, dir.dx) / dir.distance;
    for (var i = 0; i < perSide; i++) {
      final t = i / perSide;
      final wobble = noiseAmp * math.sin(t * math.pi * 2.3 + c * 1.7) +
          _jitter(i + c * perSide, noiseAmp * 0.4);
      points.add(Offset.lerp(a, b, t)! + normal * wobble);
    }
  }
  points.add(corners.first);
  return points;
}

/// [_starPoints]'in kenar titremesi eklenmiş hâli.
List<Offset> _wobblyStarPoints({
  Offset center = const Offset(200, 200),
  double outerRadius = 120,
  double innerRadius = 46,
  int perEdge = 10,
  double noiseAmp = 4,
}) {
  final corners = <Offset>[];
  for (var i = 0; i < 10; i++) {
    final r = i.isEven ? outerRadius : innerRadius;
    final angle = -math.pi / 2 + i * math.pi / 5;
    corners.add(center + Offset(r * math.cos(angle), r * math.sin(angle)));
  }
  corners.add(corners.first);
  final points = <Offset>[];
  for (var c = 0; c < 10; c++) {
    final a = corners[c];
    final b = corners[c + 1];
    final dir = b - a;
    final len = dir.distance;
    final normal = len == 0 ? Offset.zero : Offset(-dir.dy, dir.dx) / len;
    for (var i = 0; i < perEdge; i++) {
      final t = i / perEdge;
      final wobble = noiseAmp * math.sin(t * math.pi * 2 + c) +
          _jitter(i + c * perEdge, noiseAmp * 0.3);
      points.add(Offset.lerp(a, b, t)! + normal * wobble);
    }
  }
  points.add(corners.first);
  return points;
}

void main() {
  test('neredeyse mükemmel bir daire -> circle olarak tanınır', () {
    final result = recognizeShape(_circlePoints());
    expect(result, isNotNull);
    expect(result!.type, RecognizedShapeType.circle);
    expect(result.points.length, greaterThan(10));
  });

  test('neredeyse mükemmel bir kare -> square olarak tanınır', () {
    final result = recognizeShape(_squarePoints());
    expect(result, isNotNull);
    expect(result!.type, RecognizedShapeType.square);
    expect(result.points.length, 5); // 4 köşe + kapanış
  });

  test('neredeyse mükemmel bir üçgen -> triangle olarak tanınır', () {
    final result = recognizeShape(_trianglePoints());
    expect(result, isNotNull);
    expect(result!.type, RecognizedShapeType.triangle);
    expect(result.points.length, 4); // 3 köşe + kapanış
  });

  test('neredeyse mükemmel bir 5 köşeli yıldız -> star olarak tanınır', () {
    final result = recognizeShape(_starPoints());
    expect(result, isNotNull);
    expect(result!.type, RecognizedShapeType.star);
  });

  test(
    'kenarları dalgalı/köşeleri hafif yuvarlanmış bir kare -> square olarak '
    'tanınır (eski tek-epsilonlu köşe sayımı bunu çoğu zaman atlıyordu)',
    () {
      final result = recognizeShape(_wobblySquarePoints());
      expect(result, isNotNull);
      expect(result!.type, RecognizedShapeType.square);
    },
  );

  test(
    'kenarları dalgalı bir dikdörtgen (kare olmayan en-boy oranı) -> square '
    'olarak tanınır',
    () {
      final result = recognizeShape(_wobblyRectanglePoints());
      expect(result, isNotNull);
      expect(result!.type, RecognizedShapeType.square);
    },
  );

  test('kenarları dalgalı bir yıldız -> star olarak tanınır', () {
    final result = recognizeShape(_wobblyStarPoints());
    expect(result, isNotNull);
    expect(result!.type, RecognizedShapeType.star);
  });

  test('açık (başlangıca dönmeyen) bir karalama ASLA şekle çevrilmez', () {
    // El yazısı gibi: geniş bir zigzag, başlangıç noktasından ÇOK uzakta biter.
    final scribble = <Offset>[
      for (var i = 0; i < 40; i++)
        Offset(i * 10.0, 100 + 40 * math.sin(i * 0.8)),
    ];
    expect(recognizeShape(scribble), isNull);
  });

  test('çok kısa bir iz (birkaç nokta) şekle çevrilmez', () {
    final shortMark = [
      const Offset(100, 100),
      const Offset(102, 101),
      const Offset(104, 100),
    ];
    expect(recognizeShape(shortMark), isNull);
  });

  test('çok küçük (kapalı ama minik) bir iz şekle çevrilmez', () {
    // Kapalı ama 20px eşiğinin altında bir daire — yanlışlıkla bir nokta/
    // küçük karalamanın şekle dönüşmediğini doğrular.
    final tinyCircle = _circlePoints(radius: 5, n: 20);
    expect(recognizeShape(tinyCircle), isNull);
  });

  test(
    'kapalı ama düzensiz (ne daire ne çokgen) bir karalama şekle çevrilmez',
    () {
      // Başlangıcına yakın biten ama rastgele dalgalı, belirgin köşesi
      // olmayan VE dairemsiliği düşük bir döngü.
      final messyLoop = <Offset>[
        for (var i = 0; i <= 50; i++)
          Offset(
            200 + (80 + 35 * math.sin(i * 1.3)) * math.cos(2 * math.pi * i / 50),
            200 + (80 + 35 * math.cos(i * 1.7)) * math.sin(2 * math.pi * i / 50),
          ),
      ];
      final result = recognizeShape(messyLoop);
      // Ya hiç tanınmamalı ya da en kötü ihtimalle daire sayılabilir ama
      // kare/üçgen/yıldız gibi KESİN bir şekil olarak YANLIŞ sınıflanmamalı.
      if (result != null) {
        expect(result.type, RecognizedShapeType.circle);
      }
    },
  );
}
