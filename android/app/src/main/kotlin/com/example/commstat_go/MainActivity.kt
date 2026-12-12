package com.example.commstat_go

import android.content.Context
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** The screen only. The engine and its channels live in [AppEngine]. */
class MainActivity : FlutterActivity() {
    private lateinit var app: AppEngine

    override fun onCreate(savedInstanceState: Bundle?) {
        app = AppEngine.get(this)
        app.activity = this
        super.onCreate(savedInstanceState)
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine = app.engine

    override fun shouldDestroyEngineWithHost() = !app.keepRunning && app.activity == null

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        app.onPermissionsResult(requestCode, grantResults)
    }

    @Deprecated("Android's activity-result callback is required for the document picker.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        app.directedFile.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        if (app.activity === this) app.activity = null
        val closing = shouldDestroyEngineWithHost()
        super.onDestroy()
        if (closing) app.forget()
    }
}
