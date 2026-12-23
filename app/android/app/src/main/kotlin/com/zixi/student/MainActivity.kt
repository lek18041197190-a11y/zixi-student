package com.zixi.student

import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.RingtoneManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        const val CHANNEL = "com.zixi.student/keepalive"
        const val RINGTONE_CHANNEL = "com.zixi.student/ringtone"
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // 息屏来电时全屏意图（fullScreenIntent）要越过锁屏显示接听页，
        // Android 10+ 必须显式声明这两项，否则 Activity 无法在锁屏之上
        // 显示、也不会点亮屏幕——来电只响铃不弹界面
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        }
    }

    /// 来电铃声播放器（系统默认铃声循环；MethodChannel 直驱，
    /// 平台主线程串行 start/stop，无 audioplayers 的销毁/重建竞态）
    private var ringtonePlayer: MediaPlayer? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    // 登录（前台）即启动常驻前台服务——前台启动必成功，
                    // 规避 Android 12+ 切后台瞬间启动被拒导致 WakeLock 缺位
                    try {
                        val intent = Intent(this, KeepAliveService::class.java)
                            .setAction(KeepAliveService.ACTION_START)
                        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "pause" -> {
                    // app 退后台/息屏：持有 WakeLock 保持 CPU 唤醒
                    try {
                        startService(Intent(this, KeepAliveService::class.java)
                            .setAction(KeepAliveService.ACTION_PAUSE))
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "resume" -> {
                    // app 回前台：服务为常持锁（前台时屏幕锁零成本），
                    // 此调用仅保持协议兼容，服务侧不释放
                    try {
                        startService(Intent(this, KeepAliveService::class.java)
                            .setAction(KeepAliveService.ACTION_RESUME))
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "stop" -> {
                    try {
                        stopService(Intent(this, KeepAliveService::class.java))
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                // 来电时把应用拉到前台：Android 10+ 普通后台启动 Activity 会被
                // 系统静默拦截，但已授予悬浮窗权限（SYSTEM_ALERT_WINDOW）的
                // 应用豁免此限制。未授权返回 false（Dart 侧静默降级横幅通知）
                "bringToFront" -> {
                    try {
                        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M
                            && !android.provider.Settings.canDrawOverlays(this)) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
                        if (launchIntent == null) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                        startActivity(launchIntent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                // 电池优化豁免：华为/荣耀等 ROM 息屏冻结进程，前台服务+
                // WakeLock 不足以保活，必须豁免电池优化（AOSP Doze 白名单）
                "isIgnoringBatteryOptimizations" -> {
                    result.success(isIgnoringBatteryOptimizations())
                }
                "requestIgnoreBatteryOptimizations" -> {
                    requestIgnoreBatteryOptimizations(result)
                }
                // 华为/荣耀"应用启动管理"（关闭自动管理→允许自启动/关联启动/后台活动）
                "jumpToStartupManager" -> {
                    jumpToStartupManager(result)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, RINGTONE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> result.success(startRingtone())
                "stop" -> {
                    stopRingtone()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    // ============ 电池优化豁免（华为/荣耀等激进省电 ROM 的保活前提） ============

    private fun isIgnoringBatteryOptimizations(): Boolean {
        return if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
            val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
            pm.isIgnoringBatteryOptimizations(packageName)
        } else {
            true // Android 5 及以下无此机制
        }
    }

    /// 请求豁免电池优化：系统弹窗"允许 云习习 忽略电池优化？"用户确认即生效
    private fun requestIgnoreBatteryOptimizations(result: io.flutter.plugin.common.MethodChannel.Result) {
        if (android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.M) {
            result.success(true); return
        }
        if (isIgnoringBatteryOptimizations()) {
            result.success(true); return // 已豁免，幂等
        }
        try {
            val intent = Intent(
                android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                android.net.Uri.parse("package:$packageName")
            )
            startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            // 部分定制 ROM 禁用该 action：兜底跳电池优化列表页
            try {
                startActivity(Intent(android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                result.success(true)
            } catch (e2: Exception) {
                result.success(false)
            }
        }
    }

    /// 跳转华为/荣耀"应用启动管理"：用户需手动关闭"自动管理"，
    /// 允许 自启动/关联启动/后台活动 三项——厂商私有冻结机制的开关
    private fun jumpToStartupManager(result: io.flutter.plugin.common.MethodChannel.Result) {
        val manufacturer = android.os.Build.MANUFACTURER?.lowercase() ?: ""
        val candidates: List<Pair<String, String>> = when {
            manufacturer.contains("huawei") || manufacturer.contains("honor") ||
                manufacturer.contains("hihonor") -> listOf(
                // 华为 HarmonyOS / EMUI 10+
                "com.huawei.systemmanager" to "com.huawei.systemmanager.appcontrol.activity.StartupAppControlActivity",
                // 华为 EMUI 8/9
                "com.huawei.systemmanager" to "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
                // 荣耀 MagicOS（独立后自有包名）
                "com.hihonor.systemmanager" to "com.hihonor.systemmanager.appcontrol.activity.StartupAppControlActivity",
                "com.hihonor.systemmanager" to "com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
            )
            manufacturer.contains("xiaomi") || manufacturer.contains("redmi") -> listOf(
                "com.miui.securitycenter" to "com.miui.powercenter.PowerSettings",
            )
            manufacturer.contains("oppo") || manufacturer.contains("realme") ||
                manufacturer.contains("oneplus") -> listOf(
                "com.coloros.safecenter" to "com.coloros.safecenter.permission.startup.StartupAppListActivity",
                "com.oppo.safe" to "com.oppo.safe.permission.startup.StartupAppListActivity",
            )
            manufacturer.contains("vivo") || manufacturer.contains("iqoo") -> listOf(
                "com.vivo.permissionmanager" to "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
                "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager",
            )
            else -> emptyList()
        }
        for ((pkg, cls) in candidates) {
            try {
                val intent = Intent().setComponent(android.content.ComponentName(pkg, cls))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (packageManager.resolveActivity(intent, 0) != null) {
                    startActivity(intent)
                    result.success(true)
                    return
                }
            } catch (_: Exception) {}
        }
        // 兜底：跳本应用系统详情页（各 ROM 均可从"电池/耗电"进入后台限制设置）
        try {
            startActivity(Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                android.net.Uri.parse("package:$packageName")))
            result.success(true)
        } catch (e: Exception) {
            result.success(false)
        }
    }

    // ============ 来电铃声 ============

    /// 播放系统默认来电铃声（循环）+ 来电震动（循环）。
    /// 返回 false 表示无默认铃声或初始化失败，Dart 层据此回退应用内铃声。
    private fun startRingtone(): Boolean {
        stopRingtone()
        startRingVibration()
        // 振铃期间屏幕常亮：FSI 点亮屏幕后防止数秒无操作又被系统熄灭
        runOnUiThread { window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
        return try {
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE) ?: return false
            ringtonePlayer = MediaPlayer().apply {
                setDataSource(applicationContext, uri)
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                )
                isLooping = true
                setOnPreparedListener { mp -> mp.start() }
                setOnErrorListener { mp, _, _ ->
                    try { mp.release() } catch (_: Exception) {}
                    ringtonePlayer = null
                    true
                }
                prepareAsync()
            }
            true
        } catch (e: Exception) {
            ringtonePlayer = null
            false
        }
    }

    /// 来电震动器（与铃声同步循环：震 600ms 停 600ms）
    private var ringVibrator: android.os.Vibrator? = null

    private fun startRingVibration() {
        try {
            val vibrator = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
                val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as android.os.VibratorManager
                vm.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as android.os.Vibrator
            }
            ringVibrator = vibrator
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                vibrator.vibrate(
                    android.os.VibrationEffect.createWaveform(
                        longArrayOf(0, 600, 600), 0 // 从 index 0 循环：震600停600
                    )
                )
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(longArrayOf(0, 600, 600), 0)
            }
        } catch (_: Exception) {}
    }

    private fun stopRingVibration() {
        try {
            ringVibrator?.cancel()
        } catch (_: Exception) {}
        ringVibrator = null
    }

    private fun stopRingtone() {
        stopRingVibration()
        // 清除振铃期间的屏幕常亮标志（接听/拒绝/超时后恢复正常熄屏）
        runOnUiThread { window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
        try {
            ringtonePlayer?.let { if (it.isPlaying) it.stop() }
        } catch (_: Exception) {}
        try {
            ringtonePlayer?.release()
        } catch (_: Exception) {}
        ringtonePlayer = null
    }

    override fun onDestroy() {
        stopRingtone()
        super.onDestroy()
    }
}
