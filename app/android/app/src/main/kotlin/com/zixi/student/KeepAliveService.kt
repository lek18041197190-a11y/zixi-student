package com.zixi.student

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * 后台保活前台服务：提升进程优先级 + 持有 WakeLock，
 * 让 Dart 层 WebSocket 在 app 切后台/息屏后继续收消息。
 * 常驻一条低优先级通知（系统要求前台服务必须显示通知）。
 *
 * WakeLock 说明：前台服务只防进程被杀，不阻止 CPU 休眠。
 * 息屏后 CPU 挂起 → Dart 心跳定时器停摆 → 服务端心跳超时断连 →
 * 重连定时器同样停摆 → 息屏期间消息与来电信令全丢。
 * 持有 PARTIAL_WAKE_LOCK 保持 CPU 唤醒，心跳/重连持续运行。
 * 常持策略：START 即持有、登出才释放——前台/亮屏时屏幕锁本就
 * 保持 CPU 唤醒，常持零额外功耗；避免动态持锁链路任一环节
 * 失败（服务被杀、后台 startService 被拒）导致息屏失联。
 */
class KeepAliveService : Service() {

    companion object {
        const val CHANNEL_ID = "keepalive_channel"
        const val NOTIFICATION_ID = 100
        const val ACTION_START = "com.zixi.student.keepalive.START"
        const val ACTION_PAUSE = "com.zixi.student.keepalive.PAUSE"
        const val ACTION_RESUME = "com.zixi.student.keepalive.RESUME"
        @Volatile
        var isRunning = false
            private set
    }

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onCreate() {
        super.onCreate()
        createChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // 服务登录后即常驻（前台启动必成功，规避 Android 12+ 后台启动
        // 前台服务的限制窗口——切后台瞬间启动可能被系统拒绝，导致
        // WakeLock 拿不到、息屏后 Dart 冻结、来电与消息全丢）。
        // WakeLock 常持策略：START 即持有、RESUME 不释放（仅幂等补锁），
        // 登出 stop 才释放。
        when (intent?.action) {
            ACTION_PAUSE -> {
                ensureForeground()
                acquireWakeLock()
            }
            ACTION_RESUME -> ensureForeground() // 不再释放锁：消除息屏持锁失败窗口
            else -> {
                ensureForeground()
                acquireWakeLock() // START/系统重建：启动即持锁
            }
        }
        isRunning = true
        // 被系统杀掉后尝试重建（进程重启时 Dart 层会重新登录连接）
        return START_STICKY
    }

    /// 前台服务在位（未 startForeground 时补一次；已启动则幂等跳过）
    private fun ensureForeground() {
        if (isRunning) return
        val notification = buildNotification()
        // Android 10+ 必须指定前台服务类型；manifest 声明为 dataSync
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID, notification,
                android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    override fun onDestroy() {
        releaseWakeLock()
        isRunning = false
        super.onDestroy()
    }

    /** 获取部分唤醒锁：仅保持 CPU 运行（不点亮屏幕），息屏下心跳定时器不停摆 */
    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "zixi:wsKeepAlive").apply {
            // 非引用计数：服务存续期间持有一份即可，避免多次 acquire/release 不配对；
            // 无超时持有——进程被杀时系统自动回收，不会泄漏到进程外
            setReferenceCounted(false)
            acquire()
        }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        }
        wakeLock = null
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "后台消息接收",
                NotificationManager.IMPORTANCE_MIN   // 不响不震不弹横幅，仅常驻
            ).apply {
                description = "保持在线以实时接收新消息"
                setShowBadge(false)
            }
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val contentIntent = PendingIntent.getActivity(
            this, 0, launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("云习习运行中")
            .setContentText("保持消息实时接收，点击返回应用")
            .setSmallIcon(android.R.drawable.stat_notify_chat)
            .setContentIntent(contentIntent)
            .setOngoing(true)
            .build()
    }
}
