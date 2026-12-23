/// 用户模型
class UserModel {
  final int id;
  final String username;
  final String name;
  final String phone;
  final String avatarUrl;
  final int deptId;
  final int roleId;
  /// 界面语言偏好（空=未设置，跟随设备）：zh/en/ru/fr/it/de
  /// 其他端（H5）切换语言会写入；登录后可跟随该值实现跨端同步
  final String language;
  final int status;
  // [zixi-m2] 自习扩展字段（013_zixi_schema.sql）
  final int familyId; // 所属家庭，0=非家庭成员
  final String userType; // ''=存量账号(管理员等) teacher/student/parent
  final String accountStatus; // active/pending_approval(待审核)/disabled
  final bool mustChangePassword; // 1=首次登录强制改密
  final DateTime? lastLoginAt;
  final DepartmentModel? department;
  final RoleModel? role;

  UserModel({
    required this.id,
    required this.username,
    required this.name,
    this.phone = '',
    this.avatarUrl = '',
    this.deptId = 0,
    this.roleId = 0,
    this.familyId = 0,
    this.userType = '',
    this.accountStatus = 'active',
    this.mustChangePassword = false,
    this.language = '',
    this.status = 1,
    this.lastLoginAt,
    this.department,
    this.role,
  });

  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      id: (json['id'] as num?)?.toInt() ?? 0,
      username: json['username'] as String? ?? '',
      name: json['name'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      avatarUrl: json['avatar_url'] as String? ?? '',
      deptId: (json['dept_id'] as num?)?.toInt() ?? 0,
      roleId: (json['role_id'] as num?)?.toInt() ?? 0,
      language: json['language'] as String? ?? '',
      status: (json['status'] as num?)?.toInt() ?? 1,
      familyId: (json['family_id'] as num?)?.toInt() ?? 0,
      userType: json['user_type'] as String? ?? '',
      accountStatus: json['account_status'] as String? ?? 'active',
      mustChangePassword: (json['must_change_password'] as num?)?.toInt() == 1,
      lastLoginAt: json['last_login_at'] != null
          ? DateTime.tryParse(json['last_login_at'] as String)
          : null,
      department: json['department'] != null
          ? DepartmentModel.fromJson(json['department'] as Map<String, dynamic>)
          : null,
      role: json['role'] != null
          ? RoleModel.fromJson(json['role'] as Map<String, dynamic>)
          : null,
    );
  }

  /// 显示名称（优先 name，其次 username）
  String get displayName => name.isNotEmpty ? name : username;

  /// 是否管理员（role_id == 1 为管理员）
  bool get isAdmin => roleId == 1;
}

/// 部门模型
class DepartmentModel {
  final int id;
  final String name;

  DepartmentModel({required this.id, required this.name});

  factory DepartmentModel.fromJson(Map<String, dynamic> json) {
    return DepartmentModel(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
    );
  }
}

/// 角色模型
class RoleModel {
  final int id;
  final String name;

  RoleModel({required this.id, required this.name});

  factory RoleModel.fromJson(Map<String, dynamic> json) {
    return RoleModel(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
    );
  }
}

/// 权限模型
class PermissionModel {
  final int id;
  final String code;
  final String name;

  PermissionModel({required this.id, required this.code, required this.name});

  factory PermissionModel.fromJson(Map<String, dynamic> json) {
    return PermissionModel(
      id: (json['id'] as num?)?.toInt() ?? 0,
      code: json['code'] as String? ?? '',
      name: json['name'] as String? ?? '',
    );
  }
}

/// 登录结果
class LoginResult {
  final String accessToken;
  final String refreshToken;
  final int expiresIn;
  final UserModel? user;

  LoginResult({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
    this.user,
  });

  factory LoginResult.fromJson(Map<String, dynamic> json) {
    return LoginResult(
      accessToken: json['access_token'] as String? ?? '',
      refreshToken: json['refresh_token'] as String? ?? '',
      expiresIn: (json['expires_in'] as num?)?.toInt() ?? 0,
      user: json['user'] != null
          ? UserModel.fromJson(json['user'] as Map<String, dynamic>)
          : null,
    );
  }
}

/// 个人资料结果
class ProfileResult {
  final UserModel user;
  final DepartmentModel? department;
  final RoleModel? role;
  final List<PermissionModel> permissions;

  ProfileResult({
    required this.user,
    this.department,
    this.role,
    this.permissions = const [],
  });

  factory ProfileResult.fromJson(Map<String, dynamic> json) {
    return ProfileResult(
      user: UserModel.fromJson(json['user'] as Map<String, dynamic>),
      department: json['department'] != null
          ? DepartmentModel.fromJson(json['department'] as Map<String, dynamic>)
          : null,
      role: json['role'] != null
          ? RoleModel.fromJson(json['role'] as Map<String, dynamic>)
          : null,
      permissions: (json['permissions'] as List? ?? [])
          .map((e) => PermissionModel.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}
