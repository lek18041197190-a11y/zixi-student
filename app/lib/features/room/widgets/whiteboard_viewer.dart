import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 白板 DataChannel topic 名（精确对齐 H5 / 教师端 WhiteboardTopics）
class WbTopics {
  static const String state = 'wb-state'; // {open: bool}
  static const String draw = 'wb-draw'; // 逐点 {x,y,p,c,sw,t,new}
  static const String erase = 'wb-erase'; // 按笔画索引删除 {i|index|idx|strokeIndex}
  static const String clear = 'wb-clear'; // 清空
}

/// 白板点：归一化 0-1 坐标；pressure 可选（0.0~1.0，缺省按 0.5 渲染）
class WbPoint {
  final double x;
  final double y;
  final double? pressure;

  const WbPoint({required this.x, required this.y, this.pressure});
}

/// 白板笔画：按点序 Polyline 渲染；eraser 笔画以白线呈现（白板底白，视觉等效擦除）
class WbStroke {
  final int color; // ARGB int（0xFFRRGGBB）
  final double width; // 基础线宽
  final bool eraser;
  final List<WbPoint> pts;

  WbStroke({
    required this.color,
    required this.width,
    required this.eraser,
    required this.pts,
  });

  /// 笔画是否携带压感数据（整笔无 p 时保持恒定线宽渲染，向后兼容）
  bool get hasPressure => pts.any((p) => p.pressure != null);

  /// 点压感取值：缺省视为 0.5
  double pressureOf(WbPoint p) => p.pressure ?? 0.5;
}

/// 白板观看画布（纯播放端，不广播）：
/// 收到 wb-draw/wb-erase/wb-clear 事件后由房间控制器维护 strokes，
/// version 递增触发重绘。渲染对齐 H5 redrawWb/drawWbSeg：
/// - 缺省压感 0.5；带压感时逐段线宽 = width * (0.35 + 0.65 * 两点平均压感)
/// - 笔画按点序 Polyline 绘制；eraser 笔画绘制为白色（底色白，等效擦除）
class WhiteboardViewer extends StatelessWidget {
  final List<WbStroke> strokes;
  final int version; // 递增触发重绘（shouldRepaint 依据）

  const WhiteboardViewer({
    super.key,
    required this.strokes,
    this.version = 0,
  });

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.white,
      child: CustomPaint(
        painter: _WbPainter(strokes: strokes, version: version),
        size: Size.infinite,
      ),
    );
  }
}

class _WbPainter extends CustomPainter {
  final List<WbStroke> strokes;
  final int version;

  _WbPainter({required this.strokes, required this.version});

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      if (s.pts.isEmpty) continue;
      final color = s.eraser ? Colors.white : Color(s.color & 0xffffff | 0xff000000);
      if (!s.hasPressure) {
        // 恒定线宽：整笔一条 Polyline（单点不渲染，对齐 H5 redrawWb）
        if (s.pts.length < 2) continue;
        final paint = Paint()
          ..color = color
          ..strokeWidth = s.width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke;
        final path = ui.Path()
          ..moveTo(s.pts.first.x * size.width, s.pts.first.y * size.height);
        for (var i = 1; i < s.pts.length; i++) {
          path.lineTo(s.pts[i].x * size.width, s.pts[i].y * size.height);
        }
        canvas.drawPath(path, paint);
        continue;
      }
      // 压感渲染：逐段绘制，线宽随两点平均压感变化（圆头分段衔接，视觉平滑）
      for (var i = 1; i < s.pts.length; i++) {
        final a = s.pts[i - 1];
        final b = s.pts[i];
        final avg = (s.pressureOf(a) + s.pressureOf(b)) / 2;
        final paint = Paint()
          ..color = color
          ..strokeWidth = s.width * (0.35 + 0.65 * avg)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke;
        canvas.drawLine(
          Offset(a.x * size.width, a.y * size.height),
          Offset(b.x * size.width, b.y * size.height),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WbPainter oldDelegate) =>
      oldDelegate.version != version || !identical(oldDelegate.strokes, strokes);
}
