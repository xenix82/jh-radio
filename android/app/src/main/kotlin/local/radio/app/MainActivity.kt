package local.radio.app

import android.content.ActivityNotFoundException
import android.content.Intent
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "local.radio.app/song")
            .setMethodCallHandler { call, result ->
                if (call.method == "identify") result.success(identify()) else result.notImplemented()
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
