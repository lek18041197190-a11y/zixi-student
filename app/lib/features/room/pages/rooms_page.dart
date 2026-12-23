import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/api/zixi_api.dart';
import '../providers/room_provider.dart';

/// 自习室列表页：getMyRooms；can_join_now 才能点击进入（对齐 H5 RoomsPage）
class RoomsPage extends ConsumerStatefulWidget {
  const RoomsPage({super.key});

  @override
  ConsumerState<RoomsPage> createState() => _RoomsPageState();
}

class _RoomsPageState extends ConsumerState<RoomsPage> {
  List<MyRoomItem>? _rooms;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rooms = await getMyRooms(ref.read(dioProvider));
      if (!mounted) return;
      setState(() {
        _rooms = rooms;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '加载失败，请检查网络后下拉重试';
        _loading = false;
      });
    }
  }

  void _enterRoom(MyRoomItem room) {
    // 携带老师信息：老师未进房时房间页仍可发起师生单聊
    context.push(
      '${RouteName.room}?roomId=${room.id}',
      extra: RoomArgs(
        roomId: room.id,
        teacherId: room.teacherId,
        teacherName: room.teacherName,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('我的自习室')),
      body: RefreshIndicator(
        onRefresh: _load,
        color: AppTheme.brand,
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading && _rooms == null) {
      return ListView(
        // 下拉刷新容器要求可滚动；加载态铺满即可触发
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(height: 160),
          Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ],
      );
    }
    if (_error != null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const SizedBox(height: 160),
          Center(
            child: Column(
              children: [
                Text(_error!,
                    style: const TextStyle(color: AppTheme.text3, fontSize: 13)),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: _load,
                  child: const Text('重新加载'),
                ),
              ],
            ),
          ),
        ],
      );
    }
    final rooms = _rooms ?? const <MyRoomItem>[];
    if (rooms.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(height: 160),
          Center(
            child: Text('暂无自习室（请联系机构报名排课）',
                style: TextStyle(color: AppTheme.text3, fontSize: 13)),
          ),
        ],
      );
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      itemCount: rooms.length,
      itemBuilder: (context, i) => _roomCard(rooms[i]),
    );
  }

  Widget _roomCard(MyRoomItem room) {
    final windows = room.customWindows ?? const <RoomWindow>[];
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            room.name,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _statusChip(room.canJoinNow),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  room.teacherName.isNotEmpty ? '老师：${room.teacherName}' : '',
                  style:
                      const TextStyle(color: AppTheme.text2, fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                room.availableMode == 'all_day' ? '全天开放' : '按时段开放',
                style: const TextStyle(color: AppTheme.text3, fontSize: 12),
              ),
            ],
          ),
          if (room.availableMode != 'all_day' && windows.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final w in windows)
                  Text(
                    '${_weekday(w.weekday)} ${w.start}-${w.end}',
                    style: const TextStyle(color: AppTheme.text2, fontSize: 12),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed:
                  room.canJoinNow ? () => _enterRoom(room) : null,
              child: Text(room.canJoinNow ? '进入自习室' : '时段外不可进入'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusChip(bool canJoinNow) {
    final color = canJoinNow ? const Color(0xFF16A374) : AppTheme.text3;
    final bg = canJoinNow ? const Color(0x2016A374) : const Color(0x14999999);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        canJoinNow ? '● 可进入' : '未开放',
        style: TextStyle(color: color, fontSize: 11),
      ),
    );
  }

  String _weekday(int weekday) {
    const names = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    if (weekday >= 1 && weekday <= 7) return names[weekday - 1];
    return '';
  }
}
