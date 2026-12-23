import 'package:flutter/material.dart';

/// 全局根导航 key：
/// 1. 传给 GoRouter（routerConfig 模式下由 GoRouter 管理 navigator）
/// 2. 通知点击跳转聊天页：rootNavigatorKey.currentState.push(...)
final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');
