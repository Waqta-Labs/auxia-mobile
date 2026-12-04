package com.waqtalabs.auxia_mobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Mesh keep-alive: the Dart side asks for the foreground service.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MESH_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> runService(result) { MeshForegroundService.start(this) }
                    "stop" -> runService(result) { MeshForegroundService.stop(this) }
                    else -> result.notImplemented()
                }
            }
    }

    private fun runService(result: MethodChannel.Result, action: () -> Unit) {
        try {
            action()
            result.success(null)
        } catch (error: RuntimeException) {
            result.error("mesh_service", error.message, null)
        }
    }

    private companion object {
        const val MESH_CHANNEL = "pe.waqtalabs.auxia/mesh_service"
    }
}
