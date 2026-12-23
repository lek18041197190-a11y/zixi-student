import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// 机构介绍页（行知数学）
/// 一页式介绍：LOGO + 口号 + 四段简介（与 H5 /site/about 内容一致）
class OrgIntroPage extends StatelessWidget {
  const OrgIntroPage({super.key});

  static const Color brandBlue = Color(0xFF3A6291);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F8FB),
      appBar: AppBar(
        title: const Text('机构介绍'),
        backgroundColor: Colors.white,
        foregroundColor: AppTheme.text,
        elevation: 0.5,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          // 头部：LOGO + 名称 + 口号
          Container(
            padding: const EdgeInsets.symmetric(vertical: 28),
            alignment: Alignment.center,
            child: Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.asset('assets/logo.png',
                      width: 88, height: 88, fit: BoxFit.contain),
                ),
                const SizedBox(height: 14),
                const Text('行知数学',
                    style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1)),
                const SizedBox(height: 8),
                const Text('知行合一 · 以数明道',
                    style: TextStyle(
                        fontSize: 14,
                        color: brandBlue,
                        letterSpacing: 2)),
              ],
            ),
          ),
          _card('我们是谁', [
            '行知数学，植根知行合一的教育哲思，秉承「行是知之始，知是行之成」的教育内核，专注中小学数学思维深耕与学科能力进阶。',
          ]),
          _card('我们的教学', [
            '摒弃粗放刷题、被动灌输的大众化教学模式，构建「精品教研课程＋专属线上自习空间」的闭环学习体系。',
            '自研贴合课标、分层递进的数学内容，重视逻辑推导、思维建构——不止于分数提升，更塑造理科底层思考能力。',
          ]),
          _card('线上自习服务', [
            '配套精品线上自习室，配备专属督学师全程秩序管理、状态追踪；学生遇疑难即时一对一精讲点拨，当堂扫清学习卡点。',
          ]),
          _card('给家庭的承诺', [
            '以精细化陪伴、专业化督导，替代家长繁重的监督辅导工作，为家庭提供高品质、低负担的数学学习解决方案。引导学生知理、善思、笃行，在沉静专注的氛围里，建立长效自主学习力。',
          ]),
          const SizedBox(height: 28),
          const Text('知行合一 · 以数明道\n© 2026 行知数学',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.text3, fontSize: 12, height: 1.8)),
        ],
      ),
    );
  }

  Widget _card(String title, List<String> paras) {
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          for (final p in paras)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(p,
                  style: const TextStyle(
                      fontSize: 14, height: 1.8, color: AppTheme.text2)),
            ),
        ],
      ),
    );
  }
}
