package com.gymmane.app

import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.wear.tiles.TileService
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceUpdateRequester
import io.flutter.plugin.common.MethodChannel

data class WearData(val done: Int, val goal: Int, val streak: Int, val next: String, val live: Boolean)

object WearSurfaces {
    const val CHANNEL = "gymmane/wear"
    private const val PREFS = "gymmane_wear"

    private val main = Handler(Looper.getMainLooper())
    private var dart: MethodChannel? = null

    fun attach(context: Context, channel: MethodChannel) {
        dart = channel
        val app = context.applicationContext
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args != null) {
                        save(context, args)
                        refresh(context)
                    }
                    result.success(null)
                }
                "nutri" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args != null) {
                        NutritionTileStore.saveBase(app, args)
                        NutritionTileStore.requestUpdate(app)
                    }
                    result.success(null)
                }
                "takeTile" -> result.success(NutritionTileStore.take(app))
                else -> result.notImplemented()
            }
        }
    }

    fun detach() {
        dart?.setMethodCallHandler(null)
        dart = null
    }

    fun tilePending() {
        main.post { dart?.invokeMethod("tilePending", null) }
    }

    private fun save(context: Context, args: Map<*, *>) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putInt("done", (args["done"] as? Number)?.toInt() ?: 0)
            .putInt("goal", (args["goal"] as? Number)?.toInt() ?: 1)
            .putInt("streak", (args["streak"] as? Number)?.toInt() ?: 0)
            .putString("next", args["next"] as? String ?: "")
            .putBoolean("live", args["live"] as? Boolean ?: false)
            .apply()
    }

    fun read(context: Context): WearData {
        val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        return WearData(
            done = p.getInt("done", 0),
            goal = p.getInt("goal", 1).coerceAtLeast(1),
            streak = p.getInt("streak", 0),
            next = p.getString("next", "") ?: "",
            live = p.getBoolean("live", false),
        )
    }

    private fun refresh(context: Context) {
        try {
            TileService.getUpdater(context).requestUpdate(GymTileService::class.java)
        } catch (_: Throwable) {
        }
        try {
            ComplicationDataSourceUpdateRequester
                .create(context, ComponentName(context, GymComplicationService::class.java))
                .requestUpdateAll()
        } catch (_: Throwable) {
        }
    }
}
