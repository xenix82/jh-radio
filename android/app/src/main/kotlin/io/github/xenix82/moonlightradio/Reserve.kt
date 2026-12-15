package io.github.xenix82.moonlightradio

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import kotlin.math.roundToInt

/**
 * 예약 재생. 목록(JSON)은 여기 SharedPreferences가 원본이고, 알람은 "가장 빠른 것 하나"만 AlarmManager에 건다.
 * 울린 뒤/재부팅 뒤/목록을 고친 뒤마다 다시 계산해서 다음 것을 건다.
 * 항목: {"id","h","m","days":[1..7 (월=1..일=7)],"ch":채널id,"vol":0..100,"on":bool}
 */
object Reserves {
    private const val PREFS = "reserve"
    private const val NOTI = 7001
    private const val CH = "moonlight.reserve"

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun load(ctx: Context): String = prefs(ctx).getString("list", "[]")!!

    fun save(ctx: Context, json: String) {
        JSONArray(json) // 깨진 값은 여기서 예외 → 저장 안 됨
        prefs(ctx).edit().putString("list", json).apply()
        schedule(ctx)
    }

    private fun isoDay(c: Calendar) = (c.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1 // 일=1 → 7, 월=2 → 1

    /** from 이후 가장 가까운 울릴 시각. 꺼져 있거나 요일이 없으면 null. */
    private fun next(r: JSONObject, from: Long): Long? {
        if (!r.optBoolean("on", true)) return null
        val days = r.getJSONArray("days").let { a -> (0 until a.length()).map { a.getInt(it) }.toSet() }
        if (days.isEmpty()) return null
        val c = Calendar.getInstance().apply {
            timeInMillis = from
            set(Calendar.HOUR_OF_DAY, r.getInt("h")); set(Calendar.MINUTE, r.getInt("m"))
            set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }
        repeat(8) {
            if (c.timeInMillis > from && isoDay(c) in days) return c.timeInMillis
            c.add(Calendar.DAY_OF_MONTH, 1)
        }
        return null
    }

    private fun intent(ctx: Context, reserve: Boolean) = PendingIntent.getActivity(
        ctx, if (reserve) 1 else 2,
        Intent(ctx, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .apply { if (reserve) putExtra("reserve", true) },
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )

    /** 켜진 예약 중 가장 빠른 것 하나를 건다 (없으면 걸린 것을 지운다). */
    fun schedule(ctx: Context) {
        val am = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val fire = PendingIntent.getBroadcast(
            ctx, 0, Intent(ctx, ReserveReceiver::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val list = JSONArray(load(ctx))
        val now = System.currentTimeMillis()
        val best = (0 until list.length()).map { list.getJSONObject(it) }
            .mapNotNull { r -> next(r, now)?.let { it to r } }
            .minByOrNull { it.first }
        if (best == null) {
            am.cancel(fire)
            prefs(ctx).edit().remove("armed").remove("armedAt").apply()
            return
        }
        prefs(ctx).edit().putString("armed", best.second.toString()).putLong("armedAt", best.first).apply()
        // setAlarmClock: 절전(Doze)에서도 정시에 울리고, 정확한 알람 권한이 따로 필요 없다. 상태바에 알람 아이콘이 뜬다.
        am.setAlarmClock(AlarmManager.AlarmClockInfo(best.first, intent(ctx, false)), fire)
    }

    /** 지금 걸려 있는 알람 {"at":울릴 시각(ms),"ch":채널id}. 없으면 null. 화면의 "다음 예약"이 실제 알람과 어긋나지 않게 여기서 읽는다. */
    fun next(ctx: Context): String? {
        val r = prefs(ctx).getString("armed", null) ?: return null
        val at = prefs(ctx).getLong("armedAt", 0)
        if (at <= System.currentTimeMillis()) return null
        return JSONObject().put("at", at).put("ch", JSONObject(r).getString("ch")).toString()
    }

    /** 알람이 울렸다: 어떤 예약인지 적어 두고, 다음 것을 걸고, 앱을 띄운다 (잠금 화면 위로). */
    fun fired(ctx: Context) {
        val r = prefs(ctx).getString("armed", null)
        schedule(ctx)
        if (r == null) return
        val o = JSONObject(r).put("at", System.currentTimeMillis())
        prefs(ctx).edit().putString("fired", o.toString()).apply()

        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26)
            nm.createNotificationChannel(NotificationChannel(CH, "정해진 시간에 켜기", NotificationManager.IMPORTANCE_HIGH))
        val pi = intent(ctx, true)
        nm.notify(
            NOTI,
            NotificationCompat.Builder(ctx, CH)
                .setSmallIcon(R.drawable.ic_stat_radio)
                .setContentTitle("정해진 시간에 켜기")
                .setContentText("정해 둔 시간입니다. 눌러서 라디오를 켭니다")
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .setContentIntent(pi)
                .setFullScreenIntent(pi, true)
                .build()
        )
    }

    /** 앱이 가져가는 울림 정보. 5분이 지났으면 null (늦게 열었을 때 갑자기 켜지지 않게). 한 번 가져가면 지운다. */
    fun take(ctx: Context): String? {
        val s = prefs(ctx).getString("fired", null) ?: return null
        prefs(ctx).edit().remove("fired").apply()
        (ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(NOTI)
        return if (System.currentTimeMillis() - JSONObject(s).getLong("at") < 5 * 60_000) s else null
    }

    /** 시스템 미디어 볼륨을 최대의 v%로 (밤에 0이어도 들리게). */
    fun setVolume(ctx: Context, v: Int) {
        val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        am.setStreamVolume(AudioManager.STREAM_MUSIC, (max * v / 100.0).roundToInt().coerceIn(1, max), 0)
    }

    private var ring: Ringtone? = null

    /** 스트림이 안 열릴 때의 대체: 기기 기본 알람음. */
    fun ringtone(ctx: Context, on: Boolean) {
        if (!on) { ring?.stop(); ring = null; return }
        if (ring?.isPlaying == true) return
        ring = RingtoneManager.getRingtone(ctx, RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM))?.apply {
            audioAttributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
            if (Build.VERSION.SDK_INT >= 28) isLooping = true
            play()
        }
    }
}

class ReserveReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) = Reserves.fired(ctx)
}

/** 재부팅/앱 업데이트 뒤에는 알람이 지워지므로 다시 건다. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) = Reserves.schedule(ctx)
}
