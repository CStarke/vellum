package dev.vellum.vellum

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var partyKeepaliveChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PartyKeepaliveController.METHOD_CHANNEL_NAME,
        )
        partyKeepaliveChannel = channel
        PartyKeepaliveController.attachChannel(applicationContext, channel)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        partyKeepaliveChannel?.let {
            it.setMethodCallHandler(null)
            PartyKeepaliveController.detachChannel(it)
        }
        partyKeepaliveChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
