// The launch (lib/launch/whale_motion.dart has its story and timeline), painted.
//
// Everything is drawn straight onto the canvas each frame: gradients, a few paths and clips, no
// layers but a letter's fade. The one blur (the mark's shadow under the water) is a mask filter
// on a single path. The hero is the 如意AI mark itself — the launcher's icon drops into the water,
// its shadow crosses underneath, it breaks the surface and leaps up onto the stage — so nothing
// here has to morph one outline into another: the mark is the same two paths all the way
// (ui/shell/ruyi_mark.g.dart).

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../launch/custom_launch.dart';
import '../../launch/whale_motion.dart';
import '../../state/app_info.dart';
import '../shell/ruyi_mark.g.dart';
import '../theme/theme.dart';

typedef _W = WhaleMotion;

/// What the whale launch keeps between frames: its colours, the system's icon, and the
/// wordmark's letters laid out once, in [text]'s family (the theme's body style: what a Text
/// would inherit). [dispose] when the launch screen goes.
class WhaleScene {
  WhaleScene({required this.dark, this.icon, TextStyle? text})
    : colours = dark ? WhaleColours.dark : WhaleColours.light,
      _style = (text ?? const TextStyle()).merge(
        AppType.wordmark(size: WhaleMotion.wordmarkSize, color: dark ? LaunchColors.paper : LaunchColors.ink),
      ) {
    _letters = [for (final ch in AppInfo.name.split('')) _letter(ch, _style)..layout()];
    _sheened = List.filled(_letters.length, null);
  }

  final bool dark;

  /// The icon as the system's launch window drew it (with its plate), or null when it drew none.
  final ui.Image? icon;

  final WhaleColours colours;
  final TextStyle _style;
  late final List<TextPainter> _letters;

  /// The letters again, under the light that follows the sweep: laid out each frame it crosses.
  late final List<TextPainter?> _sheened;

  static TextPainter _letter(String ch, TextStyle style) => TextPainter(
    text: TextSpan(text: ch, style: style),
    textDirection: TextDirection.ltr,
    textScaler: TextScaler.noScaling,
  );

  /// Letter [i] with the sheen's centre [at] (from the letter's left) across it. Painted at its
  /// own origin, so the light falls in the same place however the engine places a shader on text.
  TextPainter _sheen(int i, double at) {
    final word = _style.color!;
    final light = Color.lerp(word, colours.sheen, colours.sheenMix)!;
    final style = _style.copyWith(
      foreground: Paint()
        ..shader = ui.Gradient.linear(Offset(at - 26, 0), Offset(at + 26, 0), [word, light, word], const [0, 0.5, 1]),
    );
    final letter = _sheened[i] ??= _letter(AppInfo.name[i], style);
    return letter
      ..text = TextSpan(text: AppInfo.name[i], style: style)
      ..layout();
  }

  void dispose() {
    for (final letter in [..._letters, ..._sheened]) {
      letter?.dispose();
    }
  }
}

/// The launch at [progress] (0 → 1 over [WhaleMotion.total]), the stage centred on [cover]:
/// the system's icon square on the screen.
class WhalePainter extends CustomPainter {
  WhalePainter({required this.scene, required this.cover, required this.progress}) : super(repaint: progress);

  final WhaleScene scene;
  final Rect cover;
  final Animation<double> progress;

  WhaleColours get _c => scene.colours;

  @override
  void paint(Canvas canvas, Size size) {
    final t = WhaleMotion.total.inMilliseconds * progress.value;
    // The stage at the system icon's size, smaller on a short (landscape) screen so the leap fits.
    final sc = math.min(cover.width / WhaleMotion.icon, size.height / 620);
    final view = Rect.fromLTRB(
      WhaleMotion.cx - cover.center.dx / sc,
      WhaleMotion.cy - cover.center.dy / sc,
      WhaleMotion.cx + (size.width - cover.center.dx) / sc,
      WhaleMotion.cy + (size.height - cover.center.dy) / sc,
    );
    canvas
      ..save()
      ..translate(cover.center.dx, cover.center.dy)
      ..scale(sc)
      ..translate(-WhaleMotion.cx, -WhaleMotion.cy);
    _scene(canvas, t, view, cover.width / sc);
    canvas.restore();
  }

  void _scene(Canvas canvas, double t, Rect view, double coverSide) {
    final w = WhaleMotion.waterAt(t);
    final above = _surface(t, w, view, down: false);
    final below = _surface(t, w, view, down: true);
    final line = WhaleMotion.waterline(t, w);

    _water(canvas, t, w);
    _ripple(canvas, t, _W.plop, _W.cx, 64, 820, 0.48);
    _ripple(canvas, t, _W.plop + 135, _W.cx, 40, 720, 0.28);
    _ripple(canvas, t, _W.breach, _W.leapX + 8, 56, 740, 0.5);
    _ripple(canvas, t, _W.breach + 165, _W.leapX + 8, 86, 920, 0.28);
    _foam(canvas, t, _W.plop - 8, _W.cx, 16, 14, 540, 0.55);
    _foam(canvas, t, _W.breach - 18, _W.leapX + 10, 26, 22, 800, 0.72);
    _underwater(canvas, t, below);
    _waterline(canvas, t, w, line);

    // The lockup (mark, wordmark) rises and draws in at the end.
    final s = _W.settled(t);
    final lockScale = 1 - (1 - _W.lockScale) * s;
    canvas
      ..save()
      ..translate(_W.cx, _W.cy - _W.rise * s)
      ..scale(lockScale)
      ..translate(-_W.cx, -_W.cy);
    _hop(canvas, t, above, coverSide);
    _mark(canvas, t);
    _sweep(canvas, t);
    _wordmark(canvas, t, line.alpha);
    canvas.restore();

    // Over everything: the splashes, and the mark in the air (and the water it sheds).
    _splash(canvas, t, _W.plop, _W.cx, _W.plopDrops);
    _splash(canvas, t, _W.breach, _W.leapX + 8, _W.breachDrops);
    _landing(canvas, t, below);
    _markInAir(canvas, t, above);
  }

  /// Its arrival on the stage: the water parts around it and sends a ring out, and a soft halo
  /// blooms behind it, so the moment it settles is not an empty frame.
  void _landing(Canvas canvas, double t, Path below) {
    _ripple(canvas, t, _W.land, _W.cx, 54, 760, 0.5);
    _ripple(canvas, t, _W.land + 150, _W.cx, 84, 900, 0.22);
    // Its reflection in the water: squashed under the surface, fading as the lockup lifts away.
    final rp = span(t, (_W.land, _W.letters));
    if (rp > 0 && rp < 1) {
      final a = 0.30 * math.pow(1 - rp, 1.5).toDouble() * smooth(span(t, (_W.land, _W.land + 320)));
      canvas
        ..save()
        ..clipPath(below)
        ..translate(_W.cx, _W.waterY)
        ..scale(0.94, -0.62)
        ..translate(-_W.cx, -_W.cy);
      _glyph(canvas, _W.k, a * 0.95);
      canvas.restore();
    }
    final p = (t - _W.land) / 900;
    if (p <= 0 || p >= 1) return;
    final a = math.pow(math.sin(math.pi * p), 1.15).toDouble();
    final r = 64 + 34 * easeOutCubic(p);
    final centre = Offset(_W.cx, _W.cy + 26);
    canvas.drawCircle(
      centre,
      r,
      Paint()
        ..shader = ui.Gradient.radial(centre, r, [
          _c.glowInner.withValues(alpha: 0.22 * a),
          _c.glowInner.withValues(alpha: 0),
        ]),
    );
  }

  // ── The icon: the system's, with its plate, gives way to the plain mark, which hops in ──

  void _hop(Canvas canvas, double t, Path above, double coverSide) {
    if (t >= _W.hop.$2) return;
    final g = span(t, _W.gather), h = span(t, _W.hop);
    // A crouch, a stretch as it springs, a lean back and then nose down into the water.
    final gather = 0.11 * math.sin(math.pi * g) * (1 - h);
    final stretch = h > 0 ? 0.085 * math.sin(math.pi * clamp01(h / 0.42)) : 0.0;
    final dx = -5 * easeOutCubic(h);
    final dy = h < 0.36 ? -28 * _W.outCurve.transform(h / 0.36) : -28 + 148 * easeInQuad((h - 0.36) / 0.64);
    final turn = -0.075 * math.sin(math.pi * g) * (1 - h) + 0.58 * easeInQuad(h);
    final icon = scene.icon;
    final p = smooth(span(t, _W.plate));
    // The system's icon fills its square with the visible 72 of the 108 grid; the plain mark is
    // smaller. The plate fades as the mark inside it shrinks to its own size.
    final unit = icon == null ? _W.k : lerp(coverSide / _W.iconGrid, _W.k, p);
    final glyphAlpha = icon == null ? smooth(span(t, (0, 200))) : smooth(clamp01(p * 2.5));
    final pivot = Offset(_W.cx, _W.cy + 26 * unit);
    canvas.save();
    if (t > _W.plop - 120) canvas.clipPath(above);
    canvas
      ..translate(pivot.dx + dx, pivot.dy + dy)
      ..rotate(turn)
      ..scale(1 + gather * 0.65 - stretch * 0.55, 1 - gather + stretch)
      ..translate(-pivot.dx, -pivot.dy);
    _glyph(canvas, unit, glyphAlpha);
    if (icon != null && p < 1) {
      canvas.drawImageRect(
        icon,
        Rect.fromLTWH(0, 0, icon.width.toDouble(), icon.height.toDouble()),
        Rect.fromCenter(center: const Offset(_W.cx, _W.cy), width: _W.iconGrid * unit, height: _W.iconGrid * unit),
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(255, 255, 255, 1 - p),
      );
    }
    canvas.restore();
  }

  // ── The mark, crisp once it has landed: a breath of light, its own weight settling ──

  void _mark(Canvas canvas, double t) {
    if (t < _W.morph.$2) return;
    final land = _W.landScale(t), impact = _W.impact(t);
    final sy = 1 - 0.105 * impact, sx = 1 / sy;
    final pivot = _W.bellyPivot;
    // It dips into the cushion of its base and springs back up.
    canvas
      ..save()
      ..translate(pivot.dx, pivot.dy + 5.5 * impact)
      ..rotate(_W.catchTilt(t) * 0.6)
      ..scale(land * sx, (2 - land) * sy)
      ..translate(-pivot.dx, -pivot.dy);
    _glyph(canvas, _W.k, 1);
    final glow = _W.seal(t);
    if (glow > 0.01) {
      canvas
        ..save()
        ..translate(_W.cx - 54 * _W.k, _W.cy - 54 * _W.k)
        ..scale(_W.k);
      _edge(canvas, RuyiMark.ink, glow, 1);
      canvas
        ..clipPath(RuyiMark.ink)
        ..drawRect(const Rect.fromLTWH(20, 20, 70, 70), Paint()..color = _innerGlow(glow))
        ..restore();
    }
    canvas.restore();
  }

  /// The light running round [outline] ([unit] stage px a grid cell).
  void _edge(Canvas canvas, Path outline, double glow, double unit) {
    Paint line(Color colour, double alpha, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width * unit
      ..strokeJoin = StrokeJoin.round
      ..color = colour.withValues(alpha: alpha);
    canvas
      ..drawPath(outline, line(_c.glow, 0.2 * glow, 4.2))
      ..drawPath(outline, line(_c.glowInner, 0.34 * glow, 1.4));
  }

  Color _innerGlow(double glow) => _c.glowInner.withValues(alpha: _c.glowPeak * 0.42 * glow);

  // ── The light crossing the mark once, a fainter glint trailing it ──

  void _sweep(Canvas canvas, double t) {
    final sw = span(t, _W.sweep);
    if (sw <= 0 || sw >= 1) return;
    final x = 22 + _W.sweepCurve.transform(sw) * 82 - 10;
    Paint band(double from, double to, double alpha) => Paint()
      ..shader = ui.Gradient.linear(
        Offset(from, 0),
        Offset(to, 0),
        [const Color(0x00FFFFFF), Color.fromRGBO(255, 255, 255, alpha), const Color(0x00FFFFFF)],
        const [0, 0.5, 1],
      );
    canvas
      ..save()
      ..translate(_W.cx - 54 * _W.k, _W.cy - 54 * _W.k)
      ..scale(_W.k)
      ..clipPath(_markInk)
      ..translate(x, 54)
      ..rotate(0.32)
      ..drawRect(const Rect.fromLTWH(-10, -60, 20, 120), band(-10, 10, _c.sweep))
      ..drawRect(const Rect.fromLTWH(-17, -60, 6, 120), band(-17, -11, _c.sweep * 0.45))
      ..restore();
  }

  static final _markInk = RuyiMark.ink;

  // ── The water's surface: on the water, then rising with the lockup as the wordmark's line ──

  void _waterline(Canvas canvas, double t, WaterState w, ({double y, double half, double alpha}) line) {
    if (line.alpha <= 0 || line.half <= 0.5) return;
    // Once the mark has landed the line parts around it, so it reads as water either side of the
    // mark rather than a puddle spread underneath it.
    final gap = 30 * smooth(span(t, (_W.land, _W.land + 260))) * (1 - _W.settled(t));
    final path = Path();
    var first = true;
    for (var x = _W.cx - line.half; x <= _W.cx + line.half; x += 2.5) {
      if ((x - _W.cx).abs() < gap) {
        first = true;
        continue;
      }
      final y = _W.surfaceY(x, t, w.amp, line.y);
      first ? path.moveTo(x, y) : path.lineTo(x, y);
      first = false;
    }
    final c = _c.water.withValues(alpha: _c.waterLine * line.alpha);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = lerp(1.45, 1.05, w.narrow)
        ..strokeCap = StrokeCap.round
        ..shader = ui.Gradient.linear(
          Offset(_W.cx - line.half, 0),
          Offset(_W.cx + line.half, 0),
          [c.withValues(alpha: 0), c, c, c.withValues(alpha: 0)],
          const [0, 0.3, 0.7, 1],
        ),
    );
  }

  // ── The wordmark's letters coming up through the line, one by one ──

  void _wordmark(Canvas canvas, double t, double lineAlpha) {
    if (t < _W.letters) return;
    final letters = scene._letters;
    final total = letters.fold<double>(0, (sum, l) => sum + l.width);
    final sh = span(t, _W.sheen);
    final sheen = sh > 0 && sh < 1 ? _W.cx - total * 0.78 + _W.sweepCurve.transform(sh) * total * 1.56 : null;
    final rings = <(double, double)>[];
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(-1e4, -1e4, 1e4, _W.baseline + 5.2));
    var x = _W.cx - total / 2;
    for (var i = 0; i < letters.length; i++) {
      final letter = letters[i];
      final at = _W.letters + i * _W.letterGap;
      if (AppInfo.name[i] != ' ') {
        rings.add((x + letter.width / 2, at));
        final p = span(t, (at, at + 460));
        if (p > 0) {
          final top =
              _W.baseline +
              30 * (1 - easeOutBack(p, 2.15)) -
              letter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
          final alpha = clamp01(p * 3.2);
          if (alpha < 1) {
            canvas.saveLayer(
              Rect.fromLTWH(x - 2, top - 2, letter.width + 4, letter.height + 4),
              Paint()..color = Color.fromRGBO(0, 0, 0, alpha),
            );
          }
          if (sheen != null) {
            canvas
              ..save()
              ..translate(x, top);
            scene._sheen(i, sheen - x).paint(canvas, Offset.zero);
            canvas.restore();
          } else {
            letter.paint(canvas, Offset(x, top));
          }
          if (alpha < 1) canvas.restore();
        }
      }
      x += letter.width;
    }
    canvas.restore();
    // A small ring on the line where each letter breaks through.
    if (lineAlpha <= 0.02) return;
    for (final (rx, at) in rings) {
      final tp = (t - at) / 280;
      if (tp <= 0 || tp >= 1) continue;
      final r = 2 + 12 * easeOutCubic(tp);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(rx, _W.baseline + 5), width: 2 * r, height: 2 * r * 0.22),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..color = _c.water.withValues(alpha: 0.55 * math.pow(1 - tp, 1.5).toDouble() * lineAlpha),
      );
    }
  }

  // ── The mark (in the launcher's 108 grid, centred on the stage at [unit] a cell) ──

  /// The mark in its two inks: a touch lighter at the top of each shape, so it catches the light
  /// the way the icons do, and flat enough to stay the same mark as the launcher's.
  void _glyph(Canvas canvas, double unit, double alpha) {
    if (alpha <= 0) return;
    Paint ink(Shader shader) => Paint()
      ..shader = shader
      ..color = Color.fromRGBO(0, 0, 0, alpha);
    canvas
      ..save()
      ..translate(_W.cx - 54 * unit, _W.cy - 54 * unit)
      ..scale(unit)
      ..drawPath(RuyiMark.blue, ink(_linear(0, 14, 0, 96, _blue)))
      ..drawPath(RuyiMark.green, ink(_linear(0, 24, 0, 52, _green)))
      ..restore();
  }

  static const _blue = [Color(0xFF12A2E3), Color(0xFF0086C7)];
  static const _green = [Color(0xFFA8D63C), Color(0xFF8AB92A)];

  // ── Water ──

  /// Above ([down] false) or below the surface, across the whole visible stage.
  Path _surface(double t, WaterState w, Rect view, {required bool down}) {
    final path = Path()..moveTo(view.left - 4, down ? view.bottom : view.top);
    for (var x = view.left - 4; x <= view.right + 4; x += 3) {
      path.lineTo(x, WhaleMotion.surfaceY(x, t, w.amp));
    }
    return path
      ..lineTo(view.right + 4, down ? view.bottom : view.top)
      ..close();
  }

  /// The body of water: deepening downward from the surface, fading out to both sides, and a few
  /// faint bright ribbons just under the surface.
  void _water(Canvas canvas, double t, WaterState w) {
    final alpha = w.grow * w.fill;
    if (alpha <= 0 || w.half <= 0) return;
    final path = Path()..moveTo(_W.cx - w.half, _W.surfaceY(_W.cx - w.half, t, w.amp));
    for (var x = _W.cx - w.half + 3; x <= _W.cx + w.half; x += 3) {
      path.lineTo(x, _W.surfaceY(x, t, w.amp));
    }
    path
      ..lineTo(_W.cx + w.half, _W.waterY + 90)
      ..lineTo(_W.cx - w.half, _W.waterY + 90)
      ..close();
    canvas
      ..save()
      ..clipPath(path);
    // Fading out to both sides over the outer thirds (the shader), and downward (thin bands, each
    // as strong as its depth): 94 deep from just over the surface.
    final c = _c.water;
    final sides = ui.Gradient.linear(
      Offset(_W.cx - w.half, 0),
      Offset(_W.cx + w.half, 0),
      [c.withValues(alpha: 0), c, c, c.withValues(alpha: 0)],
      const [0, 1 / 3, 2 / 3, 1],
    );
    const top = _W.waterY - 4, depth = 94.0, bands = 32;
    for (var i = 0; i < bands; i++) {
      final v = (i + 0.5) / bands;
      final down = v < 0.5 ? lerp(1, 0.38, v * 2) : lerp(0.38, 0, v * 2 - 1);
      canvas.drawRect(
        Rect.fromLTRB(_W.cx - w.half, top + depth * i / bands, _W.cx + w.half, top + depth * (i + 1) / bands),
        Paint()
          ..isAntiAlias = false
          ..shader = sides
          ..color = Color.fromRGBO(0, 0, 0, _c.waterFill * down * alpha),
      );
    }
    for (var i = 0; i < 3; i++) {
      final y = _W.waterY + 12 + i * 13;
      final x = _W.cx + (i - 1) * 48 + math.sin(t * 0.0022 + i * 2.1) * 18;
      final half = (36 - i * 7) * (w.half / (1.32 * _W.icon));
      canvas.drawPath(
        Path()
          ..moveTo(x - half, y)
          ..quadraticBezierTo(x, y + math.sin(t * 0.004 + i) * 2.2, x + half, y),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..color = c.withValues(alpha: (0.11 - i * 0.025) * alpha * alpha),
      );
    }
    canvas.restore();
  }

  /// A ring spreading on the surface, thinning as it goes.
  void _ripple(Canvas canvas, double t, double at, double x, double maxR, double life, double a0) {
    final tau = (t - at) / life;
    if (tau <= 0 || tau >= 1) return;
    final r = maxR * easeOutCubic(tau);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(x, WhaleMotion.waterY), width: 2 * r, height: 2 * r * 0.18),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = lerp(1.35, 0.45, tau)
        ..color = _c.water.withValues(alpha: a0 * math.pow(1 - tau, 1.65).toDouble()),
    );
  }

  /// White water: soft puffs that swell along the surface where it broke, and melt away.
  void _foam(Canvas canvas, double t, double at, double x0, double spread, double size, double life, double a0) {
    final tau = (t - at) / life;
    if (tau <= 0 || tau >= 1) return;
    for (var i = 0; i < 6; i++) {
      final off = (i - 2.5) / 2.5;
      final local = clamp01(tau * (1 + off.abs() * 0.38));
      if (local >= 1) continue;
      final rx = size * (0.52 + 0.48 * easeOutCubic(local)) * (1 - 0.22 * off.abs());
      final alpha = a0 * math.pow(1 - local, 1.38).toDouble() * math.min(1.0, local / 0.08);
      final x = x0 + off * spread * (0.55 + 0.45 * easeOutCubic(local));
      canvas
        ..save()
        ..translate(x, WhaleMotion.waterY)
        ..scale(1, 0.44)
        ..drawCircle(Offset.zero, rx, _puff(Offset.zero, rx, alpha))
        ..restore();
    }
  }

  Paint _puff(Offset centre, double r, double alpha) => Paint()
    ..shader = ui.Gradient.radial(
      centre,
      r,
      [_c.mist.withValues(alpha: alpha), _c.mist.withValues(alpha: alpha * 0.52), _c.mist.withValues(alpha: 0)],
      const [0, 0.45, 1],
    );

  /// Under the surface: the whale's soft shadow diving and turning up toward the breach, and
  /// bubbles rising from where it passed.
  void _underwater(Canvas canvas, double t, Path below) {
    final un = span(t, _W.under);
    if (un <= 0 || un >= 1) return;
    canvas
      ..save()
      ..clipPath(below);
    // The shadow: the mark's silhouette alone, mirrored under the surface as it crosses to the
    // breach, blurred.
    final sh = _W.shadowAt(t);
    final shadowAlpha = 0.42 * math.pow(math.sin(math.pi * un), 0.8).toDouble();
    canvas
      ..save()
      ..translate(sh.at.dx, sh.at.dy)
      ..rotate(sh.angle * 0.35)
      ..scale(0.92 * sh.scale, -0.92 * sh.scale)
      ..translate(-54, -54)
      ..drawPath(
        RuyiMark.ink,
        Paint()
          ..shader = _linear(0, 24, 0, 84, [_c.back[1], _c.back[2], _c.back[1]])
          ..color = Color.fromRGBO(0, 0, 0, shadowAlpha)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.7),
      )
      ..restore();
    for (final b in _W.underBubbles) {
      final p = (t - _W.under.$1 - b.delay) / b.life;
      if (p <= 0 || p >= 1) continue;
      final centre = Offset(
        b.from.dx + b.sway * math.sin(p * b.wobble + b.phase),
        b.from.dy - (b.from.dy - _W.waterY + 4) * easeOutCubic(p),
      );
      final r = b.radius * (0.75 + 0.35 * p);
      final a = math.min(1.0, p / 0.12) * (1 - p);
      canvas
        ..drawCircle(centre, r, Paint()..color = _c.water.withValues(alpha: 0.16 * a))
        ..drawCircle(
          centre,
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.85
            ..color = _c.water.withValues(alpha: 0.65 * a),
        );
      if (r > 1.7) {
        canvas.drawCircle(
          centre.translate(-r * 0.32, -r * 0.32),
          r * 0.28,
          Paint()..color = Color.fromRGBO(255, 255, 255, 0.55 * a),
        );
      }
    }
    canvas.restore();
  }

  // ── Splashes ──

  /// Drops thrown up from the surface; each is gone the moment it falls back in.
  void _splash(Canvas canvas, double t, double at, double x0, List<Drop> drops) {
    const g = 1480.0;
    for (final d in drops) {
      final tau = (t - at - d.delay) / 1000;
      if (tau <= 0) continue;
      final x = x0 + d.vx * tau, y = WhaleMotion.waterY - 2 + d.vy * tau + 0.5 * g * tau * tau;
      final vy = d.vy + g * tau;
      if (vy > 0 && y > WhaleMotion.waterY - 1) continue;
      _drop(canvas, Offset(x, y), d.vx, vy, d.radius, math.min(1.0, tau / 0.028) * (1 - clamp01((tau - 0.32) / 0.26)));
    }
  }

  /// A drop in flight: a bead with a tail tapering back along its path, longer the faster it goes;
  /// a big one catches the light.
  void _drop(Canvas canvas, Offset at, double vx, double vy, double r, double alpha) {
    if (alpha <= 0) return;
    final v = math.max(math.sqrt(vx * vx + vy * vy), 1e-6);
    final len = math.min(r * 3.4, v * 0.0115);
    final paint = Paint()..color = _c.drop.withValues(alpha: alpha);
    if (len <= r * 1.15) {
      canvas.drawCircle(at, r, paint);
    } else {
      final ux = vx / v, uy = vy / v, a = math.atan2(uy, ux);
      final x = at.dx, y = at.dy;
      final path = Path()
        ..moveTo(x + uy * r, y - ux * r)
        ..arcTo(Rect.fromCircle(center: at, radius: r), a - math.pi / 2, math.pi, false)
        ..quadraticBezierTo(
          x - ux * len * 0.45 - uy * r * 0.5,
          y - uy * len * 0.45 + ux * r * 0.5,
          x - ux * len,
          y - uy * len,
        )
        ..quadraticBezierTo(
          x - ux * len * 0.45 + uy * r * 0.5,
          y - uy * len * 0.45 - ux * r * 0.5,
          x + uy * r,
          y - ux * r,
        )
        ..close();
      canvas.drawPath(path, paint);
    }
    if (r >= 1.45) {
      canvas.drawCircle(
        at.translate(-r * 0.25, -r * 0.28),
        r * 0.32,
        Paint()..color = Color.fromRGBO(255, 255, 255, 0.55 * alpha),
      );
    }
  }

  // ── The mark in the air: out of the water, over the crest, down onto the stage ──

  /// The leap: its own cubic, ending on the mark's own centre, so the mark drawn here and
  /// the mark the lockup draws are the same one, in the same place, when it lands at [land].
  static final _flight = [
    _W.leapStart,
    Offset(_W.cx - 0.62 * _W.icon, _W.cy - 1.7 * _W.icon),
    Offset(_W.cx + 0.16 * _W.icon, _W.cy - 1.42 * _W.icon),
    Offset(_W.cx, _W.cy),
  ];

  void _markInAir(Canvas canvas, double t, Path above) {
    if (t < _W.breach - 60 || t >= _W.land) return;
    // Water streaming off it as it breaks out, falling back into the sea.
    const g = 1280.0;
    for (final d in _W.shedDrops) {
      final tau = (t - d.at) / 1000;
      if (tau <= 0 || tau > d.life || d.from.dy > _W.waterY + 4) continue;
      final y = d.from.dy + d.vy * tau + 0.5 * g * tau * tau;
      if (y > _W.waterY) continue;
      _drop(
        canvas,
        Offset(d.from.dx + d.vx * tau, y),
        d.vx,
        d.vy + g * tau,
        d.radius,
        math.min(1.0, tau / 0.03) * (1 - tau / d.life),
      );
    }
    final u = clamp01((t - _W.breach + 60) / (_W.land - _W.breach + 60));
    // Quick off the water, cresting high, then a glide that slows to nothing as it arrives.
    final e = 1 - math.pow(1 - u, 1.55).toDouble();
    final at = _cubic(_flight, e);
    // It leaves the water leaning back, rights itself long before the crest, and stays upright on
    // the way down: the mark is not a body to be nose-first, so it only ever tips a little.
    final tilt = -0.20 * (1 - smoother(clamp01(u / 0.42)));
    final size = lerp(0.76, 1, smoother(clamp01((u - 0.04) / 0.72)));
    canvas.save();
    if (u < 0.42) canvas.clipPath(above);
    canvas
      ..translate(at.dx, at.dy)
      ..rotate(tilt)
      ..scale(size)
      ..translate(-_W.cx, -_W.cy);
    _glyph(canvas, _W.k, math.min(1.0, u * 6));
    canvas.restore();
  }

  static Offset _cubic(List<Offset> p, double u) {
    final a = math.pow(1 - u, 3).toDouble(), b = 3 * u * (1 - u) * (1 - u), c = 3 * u * u * (1 - u), d = u * u * u;
    return p[0] * a + p[1] * b + p[2] * c + p[3] * d;
  }

  static Shader _linear(double x0, double y0, double x1, double y1, List<Color> colours) => ui.Gradient.linear(
    Offset(x0, y0),
    Offset(x1, y1),
    colours,
    [for (var i = 0; i < colours.length; i++) i / (colours.length - 1)],
  );

  @override
  bool shouldRepaint(WhalePainter old) => old.scene != scene || old.cover != cover || old.progress != progress;
}

/// The whale launch's colours, for the system's light or dark launch window.
class WhaleColours {
  const WhaleColours({
    required this.back,
    required this.belly,
    required this.under,
    required this.groove,
    required this.mouth,
    required this.eye,
    required this.rim,
    required this.knob,
    required this.markBack,
    required this.markBelly,
    required this.finJoint,
    required this.water,
    required this.waterLine,
    required this.waterFill,
    required this.drop,
    required this.mist,
    required this.sweep,
    required this.sheen,
    required this.sheenMix,
    required this.glow,
    required this.glowInner,
    required this.glowPeak,
    this.eyeAlpha = 1,
  });

  /// The whale: its back (top → flank), belly, the undersides of fluke and flipper, its markings.
  final List<Color> back;
  final List<Color> belly;
  final List<Color> under;
  final Color groove;
  final Color mouth;
  final Color eye;
  final Color rim;
  final Color knob;
  final double eyeAlpha;

  /// The mark's own tail and belly colours (brand_glyph.g.dart), which the whale's go halfway to
  /// as its outline becomes the mark's; the small fin's, where it joins the tail.
  final List<Color> markBack;
  final List<Color> markBelly;
  final Color finJoint;

  final Color water;
  final double waterLine;
  final double waterFill;
  final Color drop;
  final Color mist;
  final double sweep;

  /// The wordmark's ink under the light: [sheenMix] of the way to [sheen].
  final Color sheen;
  final double sheenMix;

  /// The light along the mark's edge (outer, inner) and inside it at its brightest.
  final Color glow;
  final Color glowInner;
  final double glowPeak;

  /// [flat] of the way to the mark's colours, the markings at [keep] (by default, as much as the
  /// colours are left).
  WhaleColours toward(double flat, [double? keep]) {
    final k = keep ?? 1 - flat;
    if (flat <= 0 && k >= 1) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, flat)!;
    Color fade(Color c) => c.withValues(alpha: c.a * k);
    return WhaleColours(
      back: [mix(back[0], markBack[0]), mix(back[1], markBack[1]), mix(back[2], markBack[1])],
      belly: [mix(belly[0], markBelly[0]), mix(belly[1], markBelly[1])],
      under: [mix(under[0], markBack[1]), mix(under[1], markBack[1])],
      groove: fade(groove),
      mouth: fade(mouth),
      rim: fade(rim),
      knob: fade(knob),
      eye: eye,
      eyeAlpha: k,
      markBack: markBack,
      markBelly: markBelly,
      finJoint: finJoint,
      water: water,
      waterLine: waterLine,
      waterFill: waterFill,
      drop: drop,
      mist: mist,
      sweep: sweep,
      sheen: sheen,
      sheenMix: sheenMix,
      glow: glow,
      glowInner: glowInner,
      glowPeak: glowPeak,
    );
  }

  static const light = WhaleColours(
    back: [Color(0xFF2F4BB5), Color(0xFF4A72D4), Color(0xFF6A97E5)],
    belly: [Color(0xFFE4E9FB), Color(0xFFC3CEF4)],
    under: [Color(0xFFC9D4F6), Color(0xFFEEF1FD)],
    groove: Color.fromRGBO(118, 136, 212, 0.55),
    mouth: Color.fromRGBO(34, 46, 112, 0.5),
    eye: Color(0xFF141C52),
    rim: Color.fromRGBO(255, 255, 255, 0.48),
    knob: Color.fromRGBO(255, 255, 255, 0.55),
    markBack: [Color(0xFF4261CD), Color(0xFF5E93E1)],
    markBelly: [Color(0xFF7B8DE0), Color(0xFF7075D2)],
    finJoint: Color(0xFF4E68CE),
    water: Color.fromRGBO(123, 141, 224, 1),
    waterLine: 0.58,
    waterFill: 0.22,
    drop: Color(0xFF6B8EE0),
    mist: Color.fromRGBO(155, 180, 242, 1),
    sweep: 0.38,
    sheen: Color(0xFF6C84D8),
    sheenMix: 0.42,
    glow: Color.fromRGBO(112, 145, 232, 1),
    glowInner: Color(0xFFFFFFFF),
    glowPeak: 0.42,
  );

  static const dark = WhaleColours(
    back: [Color(0xFF7895EE), Color(0xFFA0BBF7), Color(0xFFCFE0FC)],
    belly: [Color(0xFFF5F6FF), Color(0xFFDCE3FB)],
    under: [Color(0xFFE6ECFD), Color(0xFFFFFFFF)],
    groove: Color.fromRGBO(140, 160, 230, 0.58),
    mouth: Color.fromRGBO(30, 42, 100, 0.52),
    eye: Color(0xFF1B2560),
    rim: Color.fromRGBO(255, 255, 255, 0.58),
    knob: Color.fromRGBO(255, 255, 255, 0.62),
    markBack: [Color(0xFF8FAFFA), Color(0xFFDDEEFD)],
    markBelly: [Color(0xFFCCD8FB), Color(0xFFECEAFE)],
    finJoint: Color(0xFF8EADFB),
    water: Color.fromRGBO(166, 195, 250, 1),
    waterLine: 0.54,
    waterFill: 0.16,
    drop: Color(0xFFB9CEFA),
    mist: Color.fromRGBO(205, 220, 255, 1),
    sweep: 0.48,
    sheen: Color(0xFFFFFFFF),
    sheenMix: 0.65,
    glow: Color.fromRGBO(175, 204, 255, 1),
    glowInner: Color.fromRGBO(235, 244, 255, 1),
    glowPeak: 0.30,
  );
}
