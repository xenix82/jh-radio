package io.github.xenix82.moonlightradio

import android.Manifest
import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var chan: MethodChannel? = null

    /** 예약 재생으로 열렸으면 잠금 화면 위로 올라와 화면을 켠다. */
    @Suppress("DEPRECATION")
    private fun showOverLock(i: Intent?) {
        if (i?.getBooleanExtra("reserve", false) != true) return
        window.addFlags(
            android.view.WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                android.view.WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
        )
    }

    // 앱이 이미 떠 있을 때 예약 시간이 되면 여기로 온다: Dart에 알려서 재생을 시작하게 한다.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        showOverLock(intent)
        if (intent.getBooleanExtra("reserve", false)) chan?.invokeMethod("fired", null)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        showOverLock(intent)
        // Android 13+: 알림 권한이 없으면 재생 알림/잠금 화면 컨트롤이 안 보인다.
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        chan = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moonlight/song")
        chan!!.setMethodCallHandler { call, result ->
                when (call.method) {
                    "identify" -> result.success(identify())
                    "lock" -> { Locks.set(applicationContext, call.arguments as Boolean); result.success(null) }
                    "interactive" -> // 화면(LCD)이 켜져 있나
                        result.success((applicationContext.getSystemService(Context.POWER_SERVICE) as PowerManager).isInteractive)
                    "speak" -> Speaker.speak(applicationContext, call.arguments as String, result)
                    "sms" -> { // 문자 참여: 받는 사람에 번호가 채워진 문자 작성 화면. 열 앱이 없으면 false
                        try {
                            startActivity(Intent(Intent.ACTION_SENDTO, android.net.Uri.parse("smsto:" + android.net.Uri.encode(call.arguments as String))))
                            result.success(true)
                        } catch (e: ActivityNotFoundException) {
                            result.success(false)
                        }
                    }
                    "reserveGet" -> result.success(Reserves.load(applicationContext))
                    "reserveSet" -> try {
                        Reserves.save(applicationContext, call.arguments as String)
                        result.success(true)
                    } catch (e: Exception) {
                        android.util.Log.e("moonlight", "reserveSet 실패", e)
                        result.error("save", e.toString(), null)
                    }
                    "reserveNext" -> result.success(Reserves.next(applicationContext))
                    "reserveTake" -> result.success(Reserves.take(applicationContext))
                    "volume" -> { Reserves.setVolume(applicationContext, call.arguments as Int); result.success(null) }
                    "ringtone" -> { Reserves.ringtone(applicationContext, call.arguments as Boolean); result.success(null) }
                    "open" -> { // 새 버전 받기: 브라우저로 연다. 열 앱이 없으면 false
                        try {
                            startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(call.arguments as String)))
                            result.success(true)
                        } catch (e: ActivityNotFoundException) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Shazam 바로 인식 → Shazam 앱 열기 → 구글 노래 검색. 연 것의 이름, 없으면 null. */
    private fun identify(): String? {
        val tries = listOf(
            "shazam" to Intent("com.shazam.android.intent.actions.START_TAGGING")
                .setPackage("com.shazam.android"),
            "shazam" to packageManager.getLaunchIntentForPackage("com.shazam.android"),
            "google" to Intent("com.google.android.googlequicksearchbox.MUSIC_SEARCH"),
        )
        for ((name, intent) in tries) {
            if (intent == null) continue
            try {
                startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return name
            } catch (e: ActivityNotFoundException) {
            } catch (e: SecurityException) {
            }
        }
        return null
    }
}

/** 재생 중에만 CPU/Wi-Fi를 깨워 둔다: 화면이 꺼져도 중계(HTTP)가 멈추지 않게. */
object Locks {
    private var cpu: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    @SuppressLint("WakelockTimeout")
    @Suppress("DEPRECATION")
    fun set(ctx: Context, on: Boolean) {
        if (on) {
            cpu = cpu ?: (ctx.getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "moonlight:play")
                .apply { setReferenceCounted(false) }
            // ponytail: Android 14+(API 34)는 HIGH_PERF를 LOW_LATENCY로 바꾸고, 그건 화면 꺼짐/백그라운드에선 효과 없음.
            // 대체할 잠금이 없어 그대로 둔다(13 이하에선 효과). 화면 끄고 끊기면 Wi-Fi 절전부터 의심.
            wifi = wifi ?: (ctx.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "moonlight:play")
                .apply { setReferenceCounted(false) }
            cpu!!.acquire()
            wifi!!.acquire()
        } else {
            cpu?.let { if (it.isHeld) it.release() }
            wifi?.let { if (it.isHeld) it.release() }
        }
    }
}

/** 채널 안내 음성(한국어 TTS). speak의 결과: 끝까지 읽으면 true, 끊기거나 실패하면 false. */
object Speaker {
    private val main = Handler(Looper.getMainLooper())
    private var tts: TextToSpeech? = null
    private var ready = false
    private var waiting: Pair<String, MethodChannel.Result>? = null // 엔진이 깨어나기 전에 온 요청
    private val pending = HashMap<String, MethodChannel.Result>()
    private var n = 0

    fun speak(ctx: Context, text: String, result: MethodChannel.Result) {
        waiting?.second?.success(false)
        waiting = null
        if (ready) return say(text, result)
        waiting = text to result
        if (tts == null) tts = TextToSpeech(ctx) { status -> main.post { onInit(status == TextToSpeech.SUCCESS) } }
    }

    private fun onInit(ok: Boolean) {
        val t = tts!!
        val usable = ok && t.setLanguage(Locale.KOREAN) >= TextToSpeech.LANG_AVAILABLE
        if (usable) {
            t.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            t.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(id: String?) {}
                override fun onDone(id: String?) = finish(id, true)
                @Deprecated("required override")
                override fun onError(id: String?) = finish(id, false)
                override fun onStop(id: String?, interrupted: Boolean) = finish(id, false)
            })
            ready = true
        } else {
            t.shutdown()
            tts = null // 다음 요청 때 다시 시도
        }
        val w = waiting
        waiting = null
        if (w != null) if (usable) say(w.first, w.second) else w.second.success(false)
    }

    private fun say(text: String, result: MethodChannel.Result) {
        val id = "s${n++}"
        pending[id] = result
        // QUEUE_FLUSH: 앞의 안내는 끊고 마지막 것만 (빠르게 여러 번 넘길 때)
        if (tts!!.speak(text, TextToSpeech.QUEUE_FLUSH, null, id) != TextToSpeech.SUCCESS) finish(id, false)
    }

    private fun finish(id: String?, ok: Boolean) {
        main.post { pending.remove(id)?.success(ok) }
    }
}
