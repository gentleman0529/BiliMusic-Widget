package github.naivg.bilimusic

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "local.gentleman.bilimusic/widget")
            .setMethodCallHandler { call, result ->
                if (call.method == "update") {
                    PlaybackWidget.save(
                        applicationContext,
                        call.argument<String>("title").orEmpty(),
                        call.argument<String>("author").orEmpty(),
                        call.argument<String>("art").orEmpty(),
                        call.argument<Boolean>("playing") ?: false,
                        call.argument<String>("mode").orEmpty()
                    )
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }
}
