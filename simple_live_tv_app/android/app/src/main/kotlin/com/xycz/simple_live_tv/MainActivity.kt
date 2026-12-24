package com.xycz.simple_live_tv

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val exoManager = ExoLivePlayerManager(
            applicationContext,
            flutterEngine.dartExecutor.binaryMessenger
        )
        flutterEngine
            .platformViewsController
            .registry
            .registerViewFactory(
                "simple_live_tv/exo_player_view",
                exoManager.createPlatformViewFactory()
            )
    }
}
