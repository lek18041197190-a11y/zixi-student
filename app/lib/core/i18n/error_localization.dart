import 'i18n_core.dart';

/// 后端错误码本地化
///
/// 约定（与 server/pkg/errcode/errcode.go 对齐）：
/// - 语言包内 key 为 err.{code}，如 err.20003
/// - 未覆盖的错误码回退显示服务端 message，再回退通用错误文案
String errMessage(int code, String? serverMsg) {
  final key = 'err.$code';
  final t = tr(key);
  if (t != key) return t;
  if (serverMsg != null && serverMsg.isNotEmpty && serverMsg != 'success') {
    return serverMsg;
  }
  return tr('err.unknown');
}
