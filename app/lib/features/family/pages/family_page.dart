import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/api/zixi_api.dart';
import '../../../shared/utils/zx_date.dart';
import '../../auth/providers/auth_provider.dart';

/// 家庭页（/family 路由）：家庭信息卡 + 成员列表；
/// 家长身份可创建家庭成员（返回凭据弹层提示复制保存）
class FamilyPage extends ConsumerStatefulWidget {
  const FamilyPage({super.key});

  @override
  ConsumerState<FamilyPage> createState() => _FamilyPageState();
}

class _FamilyPageState extends ConsumerState<FamilyPage> {
  FamilyDetail? _detail;
  bool _loading = true;
  String? _error;

  bool get _isParent => ref.read(authProvider).user?.userType == 'parent';

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await getMyFamily(ref.read(dioProvider));
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '家庭信息加载失败，请重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('家庭成员'),
        actions: [
          // 创建家庭成员：仅家长可见（学生隐藏入口）
          if (_isParent)
            TextButton.icon(
              onPressed: _openCreateSheet,
              icon: const Icon(Icons.person_add_alt_1, size: 18),
              label: const Text('创建成员'),
            ),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: AppTheme.text3)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _reload, child: const Text('重试')),
          ],
        ),
      );
    }
    final detail = _detail;
    if (detail == null) {
      return const Center(
        child: Text('暂无家庭信息',
            style: TextStyle(color: AppTheme.text3, fontSize: 14)),
      );
    }
    final f = detail.family;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        // 家庭信息卡
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppTheme.brandLight,
                  borderRadius: BorderRadius.circular(AppTheme.radius),
                ),
                alignment: Alignment.center,
                child: const Icon(Icons.home_outlined,
                    color: AppTheme.brand, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      f.name.isEmpty ? '我的家庭' : f.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '成员 ${f.memberCount} · 学生 ${f.studentCount}'
                      '${f.parentName.isEmpty ? '' : ' · 家长 ${f.parentName}'}',
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.text3),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 16, 4, 8),
          child: Text('成员列表',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.text2)),
        ),
        // 成员列表
        for (final m in detail.members) _memberCard(m),
        if (detail.members.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text('暂无成员',
                  style: TextStyle(color: AppTheme.text3, fontSize: 14)),
            ),
          ),
      ],
    );
  }

  Widget _memberCard(FamilyMemberItem m) {
    final isParent = m.userType == 'parent';
    final st = _statusOf(m.accountStatus);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppTheme.brandLight,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              isParent ? Icons.family_restroom : Icons.school_outlined,
              size: 20,
              color: AppTheme.brand,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        m.name.isEmpty ? m.username : m.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isParent ? '家长' : '学生',
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.text3),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: st.$2.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(st.$1,
                          style: TextStyle(fontSize: 11, color: st.$2)),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '账号 ${m.username} · '
                  '${m.phone.isEmpty ? '未绑定手机' : m.phone}',
                  style: const TextStyle(
                      fontSize: 12, color: AppTheme.text2),
                ),
                const SizedBox(height: 2),
                Text(
                  '最近登录：${_lastLogin(m.lastLoginAt)}',
                  style: const TextStyle(
                      fontSize: 11, color: AppTheme.text3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _lastLogin(String? at) {
    if (at == null || at.isEmpty) return '从未登录';
    return ZxDate.iso(at);
  }

  static (String, Color) _statusOf(String s) {
    switch (s) {
      case 'active':
        return ('正常', AppTheme.success);
      case 'pending_approval':
        return ('待审核', AppTheme.warning);
      case 'disabled':
        return ('已禁用', AppTheme.danger);
      default:
        return (s.isEmpty ? '未知' : s, AppTheme.text3);
    }
  }

  // ---- 创建家庭成员 ----

  Future<void> _openCreateSheet() async {
    final creds = await showModalBottomSheet<FamilyCredentials>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _CreateMemberSheet(dio: ref.read(dioProvider)),
    );
    if (creds == null || !mounted) return;
    _reload();
    // 弹层展示返回的账号密码凭据（仅此一次，提示复制保存）
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CredentialsDialog(creds: creds),
    );
  }
}

/// 创建成员表单：身份（家长/学生）+ 姓名 + 手机号（可选）
class _CreateMemberSheet extends StatefulWidget {
  final Dio dio;
  const _CreateMemberSheet({required this.dio});

  @override
  State<_CreateMemberSheet> createState() => _CreateMemberSheetState();
}

class _CreateMemberSheetState extends State<_CreateMemberSheet> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  String _userType = 'student';
  bool _submitting = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);
    final phone = _phoneCtrl.text.trim();
    final (creds, err) = await createFamilyMember(
      widget.dio,
      userType: _userType,
      name: _nameCtrl.text.trim(),
      phone: phone.isEmpty ? null : phone,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (err != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    Navigator.of(context).pop(creds);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('创建家庭成员',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.text)),
              const SizedBox(height: 8),
              RadioGroup<String>(
                groupValue: _userType,
                onChanged: (v) {
                  if (v != null) setState(() => _userType = v);
                },
                child: Column(
                  children: [
                    RadioListTile<String>(
                      value: 'student',
                      title: const Text('学生账号',
                          style: TextStyle(
                              fontSize: 14, color: AppTheme.text)),
                      subtitle: const Text('可进自习室、查看课表与统计',
                          style: TextStyle(
                              fontSize: 12, color: AppTheme.text3)),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                    ),
                    RadioListTile<String>(
                      value: 'parent',
                      title: const Text('家长账号',
                          style: TextStyle(
                              fontSize: 14, color: AppTheme.text)),
                      subtitle: const Text('可查看孩子课表/统计、家庭管理',
                          style: TextStyle(
                              fontSize: 12, color: AppTheme.text3)),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              TextFormField(
                controller: _nameCtrl,
                decoration: const InputDecoration(labelText: '姓名'),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? '请填写姓名' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                    labelText: '手机号（可选）'),
                validator: (v) {
                  final p = v?.trim() ?? '';
                  if (p.isEmpty) return null;
                  if (p.length < 6 || int.tryParse(p) == null) {
                    return '手机号格式不正确';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _submitting ? null : _submit,
                  child: Text(_submitting ? '创建中…' : '创建'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 创建成功凭据弹层：展示账号密码，提示复制保存
class _CredentialsDialog extends StatelessWidget {
  final FamilyCredentials creds;
  const _CredentialsDialog({required this.creds});

  void _copy(BuildContext context, String label, String value) {
    Clipboard.setData(ClipboardData(text: value));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$label已复制')));
  }

  @override
  Widget build(BuildContext context) {
    Widget row(String label, String value, {bool copyable = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Text('$label：',
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.text3)),
            Expanded(
              child: Text(
                value,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.text,
                ),
              ),
            ),
            if (copyable && value.isNotEmpty)
              GestureDetector(
                onTap: () => _copy(context, label, value),
                child: const Icon(Icons.copy_all_outlined,
                    size: 16, color: AppTheme.brand),
              ),
          ],
        ),
      );
    }

    return AlertDialog(
      title: const Text('创建成功'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '请立即复制保存以下账号密码，关闭后无法再次查看：',
            style: TextStyle(fontSize: 12, color: AppTheme.text2),
          ),
          const SizedBox(height: 12),
          row('姓名', creds.name),
          row('身份', creds.userType == 'parent' ? '家长' : '学生'),
          row('账号', creds.username, copyable: true),
          row('密码', creds.password, copyable: true),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => _copy(
            context,
            '凭据',
            '账号：${creds.username}\n密码：${creds.password}',
          ),
          child: const Text('复制全部'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('我已保存'),
        ),
      ],
    );
  }
}
