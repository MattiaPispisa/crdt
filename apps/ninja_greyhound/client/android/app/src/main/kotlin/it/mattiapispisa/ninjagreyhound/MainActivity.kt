package it.mattiapispisa.ninjagreyhound

import android.app.ActivityManager
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        val fromRecents = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState != null || fromRecents) {
            intent.data = null
        }
        removeOtherTasks()
        super.onCreate(savedInstanceState)
    }

    @Suppress("DEPRECATION")
    private fun removeOtherTasks() {
        // Only one engine at a time may use the same files.
        val current = taskId
        getSystemService(ActivityManager::class.java).appTasks
            .filter { it.taskInfo.persistentId != current }
            .forEach { it.finishAndRemoveTask() }
    }
}
