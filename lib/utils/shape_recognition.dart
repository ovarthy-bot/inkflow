/// Otomatik şekil algılama (madde: "Her zaman açık: kalemle her çizimde
/// otomatik dene"). Bu dosya KASITLI olarak saf Dart/geometri içerir — Flutter
/// widget'larına veya uygulamanın not modeline (inknote_model.dart) hiç
/// bağımlı değildir, böylece hem Windows hem Android'de birebir aynı davranır
/// hem de widget/cihaz gerektirmeden doğrudan birim testiyle doğrulanabilir.
///
/// Tasarım ilkesi: SADECE yüksek güvenilirlikte eşleşen, kapalı (başlangıç ≈
/// bitiş) ve yeterince büyük çizimler bir şekle dönüştürülür; aksi hâlde
/// `null` döner ve çağıran taraf ham çizimi OLDUĞU GİBİ bırakır. Bu, normal
/// el yazısı/karalamanın asla yanlışlıkla bir şekle dönüşmemesini garanti
/// eder — çağıran taraf (bkz. canvas_widget.dart `_onPointerUp`) zaten var
/// olan undo/redo yığınına aynı şekilde push ettiğinden, yanlış bir
/// düzeltme de her zaman tek bir "geri al" ile tersine çevrilebilir.
library;

import 'dart:math' as math;
import 'dart:ui' show Offset;

enum RecognizedShapeType { circle, square, triangle, star }

class RecognizedShape {
  final RecognizedShapeType type;
  final List<Offset> points;

  const RecognizedShape(this.type, this.points);
}

/// [rawPoints] — bir strok tamamlandığında (PointerUp) elindeki ham nokta
/// listesi. Kapalı bir geometrik şekle yeterince benziyorsa o şeklin TEMİZ
/// (düzgün) nokta listesini döndürür; benzemiyorsa (ör. el yazısı, açık bir
/// karalama, çok küçük/çok kısa bir iz) `null` döner.
RecognizedShape? recognizeShape(List<Offset> rawPoints) {
  // Çok kısa bir iz bilinçli bir şekil denemesi olamaz (tek bir nokta/çizgi
  // parçası, ya da yanlışlıkla değen kalem ucu).
  if (rawPoints.length < 10) return null;

  var minX = rawPoints.first.dx, maxX = rawPoints.first.dx;
  var minY = rawPoints.first.dy, maxY = rawPoints.first.dy;
  for (final p in rawPoints) {
    if (p.dx < minX) minX = p.dx;
    if (p.dx > maxX) maxX = p.dx;
    if (p.dy < minY) minY = p.dy;
    if (p.dy > maxY) maxY = p.dy;
  }
  final width = maxX - minX;
  final height = maxY - minY;
  // Çok küçük bir iz (ör. bir nokta/kısa tik) şekil olarak değerlendirilmez.
  if (width < 20 || height < 20) return null;
  final diagonal = math.sqrt(width * width + height * height);

  // Kapalılık testi: başlangıç ve bitiş noktası birbirine yakın değilse bu
  // kapalı bir şekil denemesi değildir (el yazısının büyük çoğunluğu başladığı
  // noktaya geri dönmez) — açık karalamalar/el yazısı burada elenir.
  final closureDist = (rawPoints.last - rawPoints.first).distance;
  if (closureDist > diagonal * 0.28) return null;

  final perimeter = _polylinePerimeter(rawPoints);
  final area = _polygonArea(rawPoints);
  if (perimeter <= 0 || area <= 0) return null;
  final circularity = (4 * math.pi * area) / (perimeter * perimeter);

  final simplified = _simplifyClosedPolyline(rawPoints, diagonal * 0.045);
  // simplified her zaman kapalıdır (ilk ve son nokta aynı); köşe sayısı için
  // o yinelenen son noktayı saymıyoruz.
  final cornerCount = simplified.length - 1;

  final center = Offset((minX + maxX) / 2, (minY + maxY) / 2);

  // Daire/Elips: belirgin köşeleri yok (RDP sadeleştirmesi hâlâ birçok
  // nokta bırakıyor) VE dairemsilik oranı yüksek.
  if (cornerCount >= 8 && circularity > 0.80) {
    return RecognizedShape(
      RecognizedShapeType.circle,
      _sampleEllipse(center, width / 2, height / 2),
    );
  }

  // Üçgen: üç baskın köşe.
  if (cornerCount == 3) {
    return RecognizedShape(
      RecognizedShapeType.triangle,
      _closeLoop(simplified.sublist(0, 3)),
    );
  }

  // Kare/Dikdörtgen: dört baskın köşe.
  if (cornerCount == 4) {
    return RecognizedShape(
      RecognizedShapeType.square,
      _closeLoop([
        Offset(minX, minY),
        Offset(maxX, minY),
        Offset(maxX, maxY),
        Offset(minX, maxY),
      ]),
    );
  }

  // Yıldız: 5 köşeli bir yıldızın dışbükey/içbükey (iç içe) deseni ~10
  // köşeye sadeleşir; bunu hem köşe sayısı aralığıyla hem de köşelerin
  // dönüş yönünün ard arda değiştiğini (dışbükey → içbükey → ...) doğrulayan
  // bir alternans kontrolüyle teyit ediyoruz — sıradan pürüzlü bir daire ya
  // da çokgenin yanlışlıkla yıldız sayılmasını önler.
  if (cornerCount >= 8 && cornerCount <= 12 && circularity < 0.70) {
    final corners = simplified.sublist(0, cornerCount);
    if (_isAlternatingTurnPattern(corners)) {
      return RecognizedShape(
        RecognizedShapeType.star,
        _sampleStar(center, math.min(width, height) / 2),
      );
    }
  }

  return null;
}

double _polylinePerimeter(List<Offset> pts) {
  var sum = 0.0;
  for (var i = 0; i < pts.length - 1; i++) {
    sum += (pts[i + 1] - pts[i]).distance;
  }
  return sum;
}

/// Shoelace formülü — [pts] açık bir polyline olsa da son noktadan ilk
/// noktaya kapalıymış gibi hesaplanır (strok zaten kapalılık testinden geçti).
double _polygonArea(List<Offset> pts) {
  var sum = 0.0;
  for (var i = 0; i < pts.length; i++) {
    final a = pts[i];
    final b = pts[(i + 1) % pts.length];
    sum += a.dx * b.dy - b.dx * a.dy;
  }
  return sum.abs() / 2;
}

/// Kapalı bir döngüyü (başlangıç ≈ bitiş) Ramer–Douglas–Peucker ile
/// sadeleştirir. Standart RDP açık bir [başlangıç, bitiş] temel çizgisi
/// gerektirir; döngüde başlangıç≈bitiş olduğundan bu çizgi dejenere olurdu.
/// Bunun yerine başlangıca EN UZAK noktayı ikinci bir çapa olarak kullanıp
/// döngüyü iki yarıya bölüyoruz, her yarıyı ayrı ayrı sadeleştirip
/// birleştiriyoruz — kapalı eğriler için bilinen standart uyarlama.
List<Offset> _simplifyClosedPolyline(List<Offset> pts, double epsilon) {
  if (pts.length < 4) return [...pts, pts.first];

  var farIndex = 0;
  var farDist = 0.0;
  for (var i = 1; i < pts.length; i++) {
    final d = (pts[i] - pts[0]).distance;
    if (d > farDist) {
      farDist = d;
      farIndex = i;
    }
  }
  if (farIndex == 0 || farIndex == pts.length - 1) {
    // Dejenere durum (ör. neredeyse düz bir çizgi) — tek parça RDP'ye düş.
    return _rdp(pts, epsilon);
  }

  final firstHalf = _rdp(pts.sublist(0, farIndex + 1), epsilon);
  final secondHalf = _rdp(pts.sublist(farIndex), epsilon);
  return [...firstHalf.sublist(0, firstHalf.length - 1), ...secondHalf];
}

List<Offset> _rdp(List<Offset> pts, double epsilon) {
  if (pts.length < 3) return pts;
  final start = pts.first;
  final end = pts.last;
  var maxDist = 0.0;
  var index = 0;
  for (var i = 1; i < pts.length - 1; i++) {
    final d = _perpendicularDistance(pts[i], start, end);
    if (d > maxDist) {
      maxDist = d;
      index = i;
    }
  }
  if (maxDist > epsilon) {
    final left = _rdp(pts.sublist(0, index + 1), epsilon);
    final right = _rdp(pts.sublist(index), epsilon);
    return [...left.sublist(0, left.length - 1), ...right];
  }
  return [start, end];
}

double _perpendicularDistance(Offset p, Offset a, Offset b) {
  final dx = b.dx - a.dx;
  final dy = b.dy - a.dy;
  final lengthSquared = dx * dx + dy * dy;
  if (lengthSquared == 0) return (p - a).distance;
  final t = ((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / lengthSquared;
  final closest = Offset(a.dx + t * dx, a.dy + t * dy);
  return (p - closest).distance;
}

/// [corners] (kapatma noktası HARİÇ) boyunca yürüyüp her köşedeki dönüş
/// yönünün (çapraz çarpımın işareti) kaç kez değiştiğini sayar. Bir yıldızın
/// dış/iç köşeleri art arda zıt yönde döner; neredeyse her köşede işaret
/// değişmesi beklenir.
bool _isAlternatingTurnPattern(List<Offset> corners) {
  final n = corners.length;
  if (n < 6) return false;
  var flips = 0;
  double? lastSign;
  for (var i = 0; i < n; i++) {
    final prev = corners[(i - 1 + n) % n];
    final curr = corners[i];
    final next = corners[(i + 1) % n];
    final v1 = curr - prev;
    final v2 = next - curr;
    final cross = v1.dx * v2.dy - v1.dy * v2.dx;
    if (cross.abs() < 1e-6) continue;
    final sign = cross.sign;
    if (lastSign != null && sign != lastSign) flips++;
    lastSign = sign;
  }
  return flips >= n - 2;
}

List<Offset> _closeLoop(List<Offset> pts) => [...pts, pts.first];

List<Offset> _sampleEllipse(Offset center, double rx, double ry, {int n = 64}) {
  return [
    for (var i = 0; i <= n; i++)
      Offset(
        center.dx + rx * math.cos(2 * math.pi * i / n),
        center.dy + ry * math.sin(2 * math.pi * i / n),
      ),
  ];
}

/// Kutunun içine çizilmiş, "yukarı bakan" düzgün 5 köşeli bir yıldız
/// (pentagram) — kullanıcının çizdiği yıldızın gerçek dönüşünü/düzensiz
/// kollarını tahmin etmeye çalışmak yerine, bilinçli olarak sade ve öngörülebilir
/// bir v1: her zaman aynı standart oryantasyon.
List<Offset> _sampleStar(Offset center, double outerRadius) {
  const innerRatio = 0.382;
  final innerRadius = outerRadius * innerRatio;
  final points = <Offset>[];
  for (var i = 0; i < 10; i++) {
    final r = i.isEven ? outerRadius : innerRadius;
    // -90°'den başlar (yukarı bakan uç) ve 36°'lik adımlarla ilerler.
    final angle = -math.pi / 2 + i * math.pi / 5;
    points.add(
      Offset(center.dx + r * math.cos(angle), center.dy + r * math.sin(angle)),
    );
  }
  return _closeLoop(points);
}
