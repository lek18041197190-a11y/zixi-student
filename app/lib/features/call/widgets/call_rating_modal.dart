import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_client.dart';
import '../../../shared/api/zixi_api.dart';
import '../providers/call_provider.dart';

/// 通话结束评分弹层（1-5 星；学生身份 + duration>0 触发，跳过不再弹）
class CallRatingModal extends ConsumerStatefulWidget {
  const CallRatingModal({super.key});

  @override
  ConsumerState<CallRatingModal> createState() => _CallRatingModalState();
}

class _CallRatingModalState extends ConsumerState<CallRatingModal> {
  int _rating = 5;
  bool _busy = false;

  static const _hints = ['', '很不满意', '不满意', '一般', '满意', '非常满意'];

  Future<void> _submit() async {
    final pending = ref.read(callProvider).pendingRating;
    if (pending == null || _busy) return;
    setState(() => _busy = true);
    final err = await rateCall(ref.read(dioProvider), pending.callId, _rating);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err == null) {
      ref.read(callProvider.notifier).clearPendingRating();
      _toast('感谢你的评价');
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    } else {
      _toast(err.isNotEmpty ? err : '提交失败，请稍后在"统计"页查看');
    }
  }

  void _skip() {
    ref.read(callProvider.notifier).clearPendingRating();
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final pending = ref.watch(callProvider.select((s) => s.pendingRating));
    if (pending == null) return const SizedBox.shrink();
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('为本次通话评分',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Color(0xFF0F172A))),
              const SizedBox(height: 4),
              Text(
                '${pending.peerName.isNotEmpty ? pending.peerName : '老师'} · 一对一辅导已结束',
                style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var n = 1; n <= 5; n++)
                    GestureDetector(
                      onTap: () => setState(() => _rating = n),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Icon(
                          Icons.star,
                          size: 32,
                          color: n <= _rating
                              ? const Color(0xFFF59E0B)
                              : const Color(0xFFE2E8F0),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '$_rating 星 · ${_hints[_rating]}',
                style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _skip,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF475569),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      child: const Text('跳过'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy ? null : _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      child: Text(_busy ? '提交中…' : '提交评价'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
