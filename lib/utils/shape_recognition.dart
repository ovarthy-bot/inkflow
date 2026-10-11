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

  // Üçgen ve Kare/Dikdörtgen: tek bir epsilon'a bağlı RDP köşe SAYISININ
  // tam olarak 3 ya da 4 olmasını istemek, el titremesi/köşe yuvarlanması
  // karşısında çok kırılgan (gerçek bir kare çoğu zaman 5-7 köşeye
  // sadeleşir). Bunun yerine dışbükey gövdeyi (convex hull) baskın N köşeye
  // indirip (komşularıyla oluşturduğu üçgen alanı en küçük olan köşeyi tekrar
  // tekrar kaldırarak — Visvalingam–Whyatt'ın kapalı çokgen uyarlaması),
  // ortaya çıkan N-genin alanının HAM alana ne kadar yakın olduğuna
  // bakıyoruz. Gerçek bir üçgende/karede bu oran ~1'e yakın kalır; yanlış N
  // seçilirse (ör. bir kareden bir köşe daha düşürülürse) oran belirgin
  // şekilde düşer (bir köşeyi düşürmek dörtgeni ikiye böler, ~0.5), bu da iki
  // şekli gürültü seviyesinden bağımsız biçimde ayırt etmemizi sağlar.
  final hull = _convexHull(rawPoints);
  final hullArea = hull.length >= 3 ? _polygonArea(hull) : 0.0;
  // Üçgen/kare testlerine girmeden önce şeklin zaten büyük ölçüde DIŞBÜKEY
  // olduğundan emin oluyoruz (ham alan ≈ dışbükey gövde alanı). Bir yıldızın
  // iç köşeleri hull'a hiç girmediğinden onun gövdesi (ör. 5 dış uca ait bir
  // beşgen) ham alandan belirgin şekilde büyük olur — bu da yıldızın bir
  // üçgene/dörtgene indirgenip alan uyumuyla yanlışlıkla eşleşmesini (iki
  // şeklin alanı tesadüfen yakın çıkabiliyor) testten ÖNCE eler.
  final isApproximatelyConvex = hullArea > 0 && area / hullArea > 0.87;

  if (isApproximatelyConvex && hull.length >= 3) {
    final tri = _reduceToDominant(hull, 3);
    final triFit = _symmetricFitRatio(_polygonArea(tri), area);
    if (triFit > 0.84) {
      return RecognizedShape(RecognizedShapeType.triangle, _closeLoop(tri));
    }
  }

  if (isApproximatelyConvex && hull.length >= 4) {
    final quad = _reduceToDominant(hull, 4);
    final quadFit = _symmetricFitRatio(_polygonArea(quad), area);
    if (quadFit > 0.84) {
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
  }

  // Yıldız: 5 köşeli bir yıldızın dışbükey/içbükey (iç içe) deseni ~10
  // köşeye sadeleşir; bunu hem köşe sayısı aralığıyla hem de köşelerin
  // dönüş yönünün ard arda değiştiğini (dışbükey → içbükey → ...) doğrulayan
  // bir alternans kontrolüyle teyit ediyoruz — sıradan pürüzlü bir daire ya
  // da çokgenin yanlışlıkla yıldız sayılmasını önler. Tek bir epsilon yerine
  // birkaç epsilon deneyip HERHANGİ birinde tutarlı bir desen bulmak, gürültü
  // genliğine göre tek bir sabit değerin bazı strokları atlamasını önler.
  if (circularity < 0.75 && _looksLikeStar(rawPoints, diagonal)) {
    return RecognizedShape(
      RecognizedShapeType.star,
      _sampleStar(center, math.min(width, height) / 2),
    );
  }

  return null;
}

bool _looksLikeStar(List<Offset> rawPoints, double diagonal) {
  for (final epsilonFactor in [0.03, 0.045, 0.06, 0.08, 0.10]) {
    final simplified = _simplifyClosedPolyline(
      rawPoints,
      diagonal * epsilonFactor,
    );
    final cornerCount = simplified.length - 1;
    if (cornerCount < 7 || cornerCount > 13) continue;
    final corners = simplified.sublist(0, cornerCount);
    if (_isAlternatingTurnPattern(corners)) return true;
  }
  return false;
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
  // Gerçek el çiziminde tek bir köşe (ör. iç köşelerden biri dışa taşıp
  // yön değişimini "yutabilir") beklenen alternansı bozabilir; bu yüzden
  // HER köşenin değil, köşelerin büyük çoğunluğunun (en az %70'inin) işaret
  // değiştirmesini istiyoruz — tam alternans aramak gürültüye karşı çok
  // kırılgandı.
  return flips >= (n * 0.7).floor();
}

List<Offset> _closeLoop(List<Offset> pts) => [...pts, pts.first];

/// Andrew'in monotonik zincir algoritmasıyla dışbükey gövde (convex hull).
/// Üçgen ve kare/dikdörtgen testleri bunun üzerinde çalışır: bir karede/
/// üçgende elin içe doğru ürettiği gürültü (noktaların şeklin İÇİNE kayması)
/// gövdeyi etkilemez — sadece DIŞA taşan noktalar gövdeye girer — bu da tek
/// bir RDP epsilon'una dayanan köşe saymaya kıyasla gürültüye karşı çok daha
/// dayanıklı bir temel sağlar.
List<Offset> _convexHull(List<Offset> points) {
  final seen = <String>{};
  final unique = <Offset>[];
  for (final p in points) {
    final key = '${(p.dx * 100).round()}_${(p.dy * 100).round()}';
    if (seen.add(key)) unique.add(p);
  }
  if (unique.length < 3) return unique;
  unique.sort((a, b) {
    if (a.dx != b.dx) return a.dx.compareTo(b.dx);
    return a.dy.compareTo(b.dy);
  });

  double cross(Offset o, Offset a, Offset b) =>
      (a.dx - o.dx) * (b.dy - o.dy) - (a.dy - o.dy) * (b.dx - o.dx);

  final lower = <Offset>[];
  for (final p in unique) {
    while (lower.length >= 2 &&
        cross(lower[lower.length - 2], lower[lower.length - 1], p) <= 0) {
      lower.removeLast();
    }
    lower.add(p);
  }
  final upper = <Offset>[];
  for (final p in unique.reversed) {
    while (upper.length >= 2 &&
        cross(upper[upper.length - 2], upper[upper.length - 1], p) <= 0) {
      upper.removeLast();
    }
    upper.add(p);
  }
  lower.removeLast();
  upper.removeLast();
  return [...lower, ...upper];
}

/// [hull] (dışbükey, sırayla, kapanış noktası HARİÇ) köşelerini [target]
/// sayıya indirir: her adımda komşularıyla oluşturduğu üçgenin alanı en
/// küçük olan (yani kaldırılması çevrelenen alanı en az değiştiren) köşeyi
/// kaldırır — Visvalingam–Whyatt çizgi sadeleştirmesinin kapalı çokgen
/// uyarlaması. Tek bir mesafe eşiğine (epsilon) dayanan RDP'nin aksine,
/// gürültü genliğinden bağımsız olarak HER ZAMAN tam [target] köşe
/// döndürür; şeklin gerçekten o kadar köşesi olup olmadığı ayrı bir alan
/// uyumu testiyle (bkz. [_symmetricFitRatio] kullanım yerleri) doğrulanır.
List<Offset> _reduceToDominant(List<Offset> hull, int target) {
  if (hull.length <= target) return hull;
  final pts = [...hull];
  while (pts.length > target) {
    final n = pts.length;
    var minArea = double.infinity;
    var minIndex = 0;
    for (var i = 0; i < n; i++) {
      final prev = pts[(i - 1 + n) % n];
      final curr = pts[i];
      final next = pts[(i + 1) % n];
      final a = _triangleArea(prev, curr, next);
      if (a < minArea) {
        minArea = a;
        minIndex = i;
      }
    }
    pts.removeAt(minIndex);
  }
  return pts;
}

double _triangleArea(Offset a, Offset b, Offset c) =>
    ((b.dx - a.dx) * (c.dy - a.dy) - (c.dx - a.dx) * (b.dy - a.dy)).abs() / 2;

/// İki alanı, hangisinin daha büyük olduğuna bakmadan [0, 1] aralığında
/// karşılaştırır (küçük/büyük). Basit bir bölme (ör. a/b) yönlü olduğundan,
/// bir yıldızın içbükey alanı [_reduceToDominant]'ın ürettiği dışbükey
/// N-genin alanından ÇOK daha küçük olduğunda oran 1'in çok üzerine
/// çıkabilir ve yanlışlıkla eşik testini geçebilirdi; bu haliyle böyle bir
/// uyumsuzluk her iki yönde de düşük bir oran olarak görünür.
double _symmetricFitRatio(double a, double b) {
  if (a <= 0 || b <= 0) return 0;
  return a < b ? a / b : b / a;
}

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
