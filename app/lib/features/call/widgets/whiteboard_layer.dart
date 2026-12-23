import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerEvent;
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart';

// ============================================================
// 通话白板层（1对1 通话内，双方均可观看+绘制）
// 笔画经 LiveKit DataChannel 同步（对齐教师端 whiteboard_model 协议：
// topic 常量与 JSON 字段名一致，教师 PC 端/H5 端互绘互通）：
// - wb-draw  逐点 {uid,uname,ucolor,x,y,sw,c,t,new,p,ts}（0-1 归一化坐标）
// - wb-erase {uid,uname,index,ts} 按笔画序号整笔删除
// - wb-clear {uid,uname,ts} 清空
// - wb-state {uid,uname,open,ts} 开关广播（由 CallController 收发）
// 压感：p 缺省按 0.5；渲染线宽 = width * (0.35 + 0.65 * 相邻点平均压感)
// ============================================================

/// DataChannel 消息主题（与教师端 WhiteboardTopics 一致）
const String kWbTopicDraw = 'wb-draw';
const String kWbTopicErase = 'wb-erase';
const String kWbTopicClear = 'wb-clear';
const String kWbTopicState = 'wb-state';

/// 缺省压感（鼠标/触屏等无压感输入统一取中值）
const double kWbDefaultPressure = 0.5;

const List<int> kWbColors = [
  0xFF000000, // 黑
  0xFFFF0000, // 红
  0xFF008800, // 绿
  0xFF0000FF, // 蓝
  0xFFFF8800, // 橙
];

const List<double> kWbWidths = [2.0, 4.0, 8.0, 16.0];

/// 白板笔画（内存存储，通话结束丢弃）
class _WbStroke {
  final int color; // ARGB（橡皮=白）
  final double width; // 基础线宽
  final bool eraser; // 橡皮（白色覆盖渲染，对齐 H5）
  final List<List<double>> pts; // [x, y, pressure]

  _WbStroke({
    required this.color,
    required this.width,
    required this.eraser,
    required this.pts,
  });
}

class WhiteboardLayer extends StatefulWidget {
  /// LiveKit Room（DataChannel 通信）
  final Room? room;

  /// 关闭回调（页面顶栏隐藏白板层）
  final VoidCallback? onClose;

  const WhiteboardLayer({super.key, required this.room, this.onClose});

  @override
  State<WhiteboardLayer> createState() => _WhiteboardLayerState();
}

class _WhiteboardLayerState extends State<WhiteboardLayer> {
  final List<_WbStroke> _strokes = [];
  // 每个绘制者当前进行中的笔画索引（多人同时绘制互不干扰）
  final Map<int, int> _activeStrokeIndex = {};

  bool _eraser = false; // 橡皮（白色覆盖）
  bool _strokeEraser = false; // 整笔擦
  int _color = kWbColors.first;
  double _width = kWbWidths[1];
  Size _canvasSize = Size.zero;
  bool _drawing = false;

  Room? _listenedRoom;
  int _myUid = 0;

  static const double _strokeEraseHitRadius = 16.0;

  @override
  void initState() {
    super.initState();
    _resolveUid();
    _listenRoom();
  }

  @override
  void didUpdateWidget(WhiteboardLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _resolveUid();
    _listenRoom();
  }

  void _resolveUid() {
    final identity = widget.room?.localParticipant?.identity ?? '';
    _myUid =
        identity.startsWith('u-') ? int.tryParse(identity.substring(2)) ?? 0 : 0;
  }

  /// 监听 DataChannel（幂等：同一 Room 只注册一次）
  void _listenRoom() {
    final room = widget.room;
    if (room == null || identical(_listenedRoom, room)) return;
    _listenedRoom = room;
    room.events.on<DataReceivedEvent>(_onData);
  }

  void _onData(DataReceivedEvent event) {
    if (!mounted) return;
    // LiveKit 不回环自己的消息；identity 比对作双保险
    if (event.participant?.identity ==
        widget.room?.localParticipant?.identity) {
      return;
    }
    try {
      final json = jsonDecode(utf8.decode(event.data));
      if (json is! Map<String, dynamic>) return;
      switch (event.topic) {
        case kWbTopicDraw:
          _handleRemoteDraw(json);
          break;
        case kWbTopicErase:
          _handleRemoteErase(json);
          break;
        case kWbTopicClear:
          _handleRemoteClear(json);
          break;
      }
    } catch (_) {}
  }

  void _handleRemoteDraw(Map<String, dynamic> json) {
    final uid = (json['uid'] as num?)?.toInt() ?? 0;
    final p = _parsePressure(json['p']);
    final pt = <double>[
      ((json['x'] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0),
      ((json['y'] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0),
      p,
    ];
    setState(() {
      if (json['new'] == true || !_activeStrokeIndex.containsKey(uid)) {
        _strokes.add(_WbStroke(
          color: (json['c'] as num?)?.toInt() ?? 0xFF000000,
          width: (json['sw'] as num?)?.toDouble() ?? 4,
          eraser: json['t'] == 'eraser',
          pts: [pt],
        ));
        _activeStrokeIndex[uid] = _strokes.length - 1;
      } else {
        final idx = _activeStrokeIndex[uid]!;
        if (idx >= _strokes.length) {
          _strokes.add(_WbStroke(
            color: (json['c'] as num?)?.toInt() ?? 0xFF000000,
            width: (json['sw'] as num?)?.toDouble() ?? 4,
            eraser: json['t'] == 'eraser',
            pts: [pt],
          ));
          _activeStrokeIndex[uid] = _strokes.length - 1;
        } else {
          _strokes[idx].pts.add(pt);
        }
      }
    });
  }

  void _handleRemoteErase(Map<String, dynamic> json) {
    final idx = (json['index'] as num?)?.toInt() ?? -1;
    if (idx < 0 || idx >= _strokes.length) return;
    setState(() => _removeStrokeAt(idx));
  }

  void _handleRemoteClear(Map<String, dynamic> json) {
    setState(() {
      _strokes.clear();
      _activeStrokeIndex.clear();
    });
  }

  double _parsePressure(Object? v) {
    final p = (v as num?)?.toDouble();
    if (p == null || p.isNaN) return kWbDefaultPressure;
    return p.clamp(0.0, 1.0);
  }

  /// 按索引删除笔画，并维护进行中笔画索引（删除后索引前移）
  void _removeStrokeAt(int index) {
    if (index < 0 || index >= _strokes.length) return;
    _strokes.removeAt(index);
    final shifted = <int, int>{};
    _activeStrokeIndex.forEach((uid, idx) {
      if (idx == index) return; // 进行中的笔画被删：取消其进行中状态
      shifted[uid] = idx > index ? idx - 1 : idx;
    });
    _activeStrokeIndex
      ..clear()
      ..addAll(shifted);
  }

  void _send(Map<String, dynamic> msg, String topic) {
    final room = widget.room;
    if (room == null) return;
    try {
      room.localParticipant?.publishData(
        utf8.encode(jsonEncode(msg)),
        topic: topic,
        reliable: true,
      );
    } catch (_) {}
  }

  // ============ 本地绘制 ============

  void _onPointerDown(PointerEvent e) {
    if (_canvasSize.isEmpty) return;
    _drawing = true;
    if (_strokeEraser) {
      _eraseStrokesAt(e.localPosition);
      return;
    }
    final pt = _toPt(e.localPosition, e);
    setState(() {
      _strokes.add(_WbStroke(
        color: _eraser ? 0xFFFFFFFF : _color,
        width: _eraser ? _width * 3 : _width,
        eraser: _eraser,
        pts: [pt],
      ));
      _activeStrokeIndex[_myUid] = _strokes.length - 1;
    });
    _sendPoint(pt, true);
  }

  void _onPointerMove(PointerEvent e) {
    if (!_drawing) return;
    if (_strokeEraser) {
      _eraseStrokesAt(e.localPosition);
      return;
    }
    final idx = _activeStrokeIndex[_myUid];
    if (idx == null || idx >= _strokes.length) return;
    final last = _strokes[idx].pts.last;
    final dx = e.localPosition.dx - last[0] * _canvasSize.width;
    final dy = e.localPosition.dy - last[1] * _canvasSize.height;
    if (dx * dx + dy * dy < 4) return; // 距离小于2像素跳过，减少传输量

    final pt = _toPt(e.localPosition, e);
    setState(() => _strokes[idx].pts.add(pt));
    _sendPoint(pt, false);
  }

  void _onPointerUp() {
    _drawing = false;
    _activeStrokeIndex.remove(_myUid);
  }

  List<double> _toPt(Offset pos, PointerEvent e) {
    final x = (_canvasSize.width > 0)
        ? (pos.dx / _canvasSize.width).clamp(0.0, 1.0)
        : 0.0;
    final y = (_canvasSize.height > 0)
        ? (pos.dy / _canvasSize.height).clamp(0.0, 1.0)
        : 0.0;
    // 手写笔透传实时压感；鼠标/触屏取缺省 0.5
    final kind = e.kind;
    var p = kWbDefaultPressure;
    if (kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus) {
      p = e.pressure.clamp(0.0, 1.0);
    }
    return [x, y, p];
  }

  void _sendPoint(List<double> pt, bool isNew) {
    final eraser = _eraser;
    _send(<String, dynamic>{
      'uid': _myUid,
      'uname': '',
      'ucolor': _eraser ? 0xFFFFFFFF : _color,
      'x': pt[0],
      'y': pt[1],
      'sw': eraser ? _width * 3 : _width,
      'c': eraser ? 0xFFFFFFFF : _color,
      't': eraser ? 'eraser' : 'pen',
      if (isNew) 'new': true,
      'p': pt[2],
      'ts': DateTime.now().millisecondsSinceEpoch,
    }, kWbTopicDraw);
  }

  /// 整笔擦：删除命中的笔画并广播 erase 事件
  void _eraseStrokesAt(Offset pos) {
    if (_canvasSize.isEmpty) return;
    for (var i = _strokes.length - 1; i >= 0; i--) {
      final stroke = _strokes[i];
      if (stroke.pts.isEmpty) continue;
      double minDist = double.infinity;
      if (stroke.pts.length == 1) {
        minDist = (pos -
                Offset(stroke.pts.first[0] * _canvasSize.width,
                    stroke.pts.first[1] * _canvasSize.height))
            .distance;
      } else {
        for (var j = 0; j < stroke.pts.length - 1; j++) {
          final a = Offset(stroke.pts[j][0] * _canvasSize.width,
              stroke.pts[j][1] * _canvasSize.height);
          final b = Offset(stroke.pts[j + 1][0] * _canvasSize.width,
              stroke.pts[j + 1][1] * _canvasSize.height);
          minDist = math.min(minDist, _distanceToSegment(pos, a, b));
        }
      }
      if (minDist < _strokeEraseHitRadius) {
        setState(() => _removeStrokeAt(i));
        _send(<String, dynamic>{
          'uid': _myUid,
          'uname': '',
          'index': i,
          'ts': DateTime.now().millisecondsSinceEpoch,
        }, kWbTopicErase);
      }
    }
  }

  double _distanceToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final l2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (l2 == 0) return (p - a).distance;
    var t = ((p - a).dx * ab.dx + (p - a).dy * ab.dy) / l2;
    t = t.clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }

  void _clear() {
    setState(() {
      _strokes.clear();
      _activeStrokeIndex.clear();
    });
    _send(<String, dynamic>{
      'uid': _myUid,
      'uname': '',
      'ts': DateTime.now().millisecondsSinceEpoch,
    }, kWbTopicClear);
  }

  // ============ UI ============

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      child: Column(
        children: [
          _buildToolbar(),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                _canvasSize = Size(constraints.maxWidth, constraints.maxHeight);
                return Stack(
                  children: [
                    Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: _onPointerDown,
                      onPointerMove: _onPointerMove,
                      onPointerUp: (_) => _onPointerUp(),
                      onPointerCancel: (_) => _onPointerUp(),
                      child: CustomPaint(
                        painter: _WhiteboardPainter(strokes: _strokes),
                        size: Size.infinite,
                      ),
                    ),
                    // 提示 + 关闭
                    Positioned(
                      top: 8,
                      left: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text('通话白板 · 双方可绘制',
                            style: TextStyle(color: Colors.white, fontSize: 11)),
                      ),
                    ),
                    if (widget.onClose != null)
                      Positioned(
                        top: 8,
                        right: 12,
                        child: Material(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(16),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: widget.onClose,
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.close,
                                      size: 14, color: Colors.white),
                                  SizedBox(width: 4),
                                  Text('收起白板',
                                      style: TextStyle(
                                          color: Colors.white, fontSize: 12)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: const BoxDecoration(
        color: Color(0xFFF5F6F8),
        border: Border(bottom: BorderSide(color: Color(0xFFE5E6EB))),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _ToolButton(
              icon: Icons.edit,
              selected: !_eraser && !_strokeEraser,
              onTap: () => setState(() {
                _eraser = false;
                _strokeEraser = false;
              }),
            ),
            _ToolButton(
              icon: Icons.cleaning_services,
              selected: _eraser,
              onTap: () => setState(() {
                _eraser = true;
                _strokeEraser = false;
              }),
            ),
            _ToolButton(
              icon: Icons.delete_sweep,
              selected: _strokeEraser,
              onTap: () => setState(() {
                _eraser = false;
                _strokeEraser = true;
              }),
            ),
            const SizedBox(width: 8),
            for (final c in kWbColors)
              GestureDetector(
                onTap: () => setState(() {
                  _color = c;
                  _eraser = false;
                  _strokeEraser = false;
                }),
                child: Container(
                  margin: const EdgeInsets.only(right: 6),
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: !_eraser && !_strokeEraser && _color == c
                          ? const Color(0xFF2F6BFF)
                          : const Color(0xFFD4D6DD),
                      width: (!_eraser && !_strokeEraser && _color == c) ? 2 : 1,
                    ),
                  ),
                ),
              ),
            const SizedBox(width: 8),
            for (final w in kWbWidths)
              GestureDetector(
                onTap: () => setState(() => _width = w),
                child: Container(
                  margin: const EdgeInsets.only(right: 6),
                  width: 30,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _width == w ? const Color(0xFFE8F0FF) : Colors.white,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: _width == w
                          ? const Color(0xFF2F6BFF)
                          : const Color(0xFFE5E6EB),
                    ),
                  ),
                  child: Container(
                    width: w.clamp(2.0, 10.0),
                    height: w.clamp(2.0, 10.0),
                    decoration: const BoxDecoration(
                      color: Colors.black87,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: _clear,
              icon: const Icon(Icons.delete_outline, size: 16),
              label: const Text('清空', style: TextStyle(fontSize: 12)),
              style: TextButton.styleFrom(foregroundColor: Colors.red[700]),
            ),
          ],
        ),
      ),
    );
  }
}

/// 工具栏按钮
class _ToolButton extends StatelessWidget {
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _ToolButton({
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(right: 6),
        width: 34,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFE8F0FF) : Colors.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected ? const Color(0xFF2F6BFF) : const Color(0xFFE5E6EB),
          ),
        ),
        child: Icon(icon,
            size: 17,
            color:
                selected ? const Color(0xFF2F6BFF) : const Color(0xFF555555)),
      ),
    );
  }
}

/// 白板绘制器：压感渲染（线宽 = 基础宽度 * (0.35 + 0.65 * 相邻点平均压感)）；
/// 橡皮笔画以白色覆盖渲染（对齐 H5），露出白色底即"擦除"效果
class _WhiteboardPainter extends CustomPainter {
  final List<_WbStroke> strokes;

  _WhiteboardPainter({required this.strokes});

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      if (stroke.pts.isEmpty) continue;
      final paint = Paint()
        ..color = stroke.eraser ? Colors.white : Color(stroke.color)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      if (stroke.pts.length == 1) {
        // 单点笔画：圆点落痕
        final pt = stroke.pts.first;
        paint.style = PaintingStyle.fill;
        paint.strokeWidth = _segWidth(stroke, pt, pt);
        canvas.drawCircle(
            Offset(pt[0] * size.width, pt[1] * size.height),
            paint.strokeWidth / 2,
            paint);
        continue;
      }
      for (var i = 1; i < stroke.pts.length; i++) {
        paint.strokeWidth = _segWidth(stroke, stroke.pts[i - 1], stroke.pts[i]);
        canvas.drawPath(
            _segmentPath(stroke.pts, i, size), paint);
      }
    }
  }

  /// 段宽 = 基础宽度 * (0.35 + 0.65 * 相邻两点平均压感)
  double _segWidth(_WbStroke stroke, List<double> a, List<double> b) {
    final avgP = ((a[2] + b[2]) / 2).clamp(0.0, 1.0);
    return stroke.width * (0.35 + 0.65 * avgP);
  }

  /// 第 i 段路径：端点 = 相邻原始点的中点，控制点 = 原始点（平滑近似）
  Path _segmentPath(List<List<double>> pts, int i, Size size) {
    Offset of(List<double> p) => Offset(p[0] * size.width, p[1] * size.height);
    final start = i == 1
        ? of(pts[0])
        : Offset((of(pts[i - 1]).dx + of(pts[i]).dx) / 2,
            (of(pts[i - 1]).dy + of(pts[i]).dy) / 2);
    final end = i == pts.length - 1
        ? of(pts[i])
        : Offset((of(pts[i]).dx + of(pts[i + 1]).dx) / 2,
            (of(pts[i]).dy + of(pts[i + 1]).dy) / 2);
    return Path()
      ..moveTo(start.dx, start.dy)
      ..quadraticBezierTo(of(pts[i]).dx, of(pts[i]).dy, end.dx, end.dy);
  }

  @override
  bool shouldRepaint(covariant _WhiteboardPainter oldDelegate) => true;
}
