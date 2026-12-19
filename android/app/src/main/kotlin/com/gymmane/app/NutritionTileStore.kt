package com.gymmane.app

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.wear.tiles.TileService
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale
import java.util.UUID
import kotlin.math.max
import kotlin.math.roundToInt

data class NutriPart(
    val value: String,
    val goalText: String,
    val done: Boolean,
    val frame: Int,
    val prefix: String?
)

data class NutriTileState(
    val on: Boolean,
    val water: NutriPart?,
    val protein: NutriPart?,
    val shakeG: Int?,
    val key: String,
    val freshMs: Long
)

object NutritionTileStore {
    private const val PREFS = "gymmane_nutri_tile"
    private const val BASE = "base"
    private const val PENDING = "pending"
    private const val DEV = "dev"
    private const val SEQ = "seq"
    private const val STAMP = "lastStamp"
    private const val DAY_MS = 24L * 60L * 60L * 1000L
    private const val OZ_ML = 29.5735

    private fun prefs(ctx: Context): SharedPreferences =
        ctx.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun jsonOf(v: Any?): Any = when (v) {
        null -> JSONObject.NULL
        is Map<*, *> -> {
            val o = JSONObject()
            for ((k, x) in v) o.put(k.toString(), jsonOf(x))
            o
        }
        is List<*> -> {
            val a = JSONArray()
            for (x in v) a.put(jsonOf(x))
            a
        }
        else -> v ?: JSONObject.NULL
    }

    private fun parseObject(raw: String?): JSONObject? {
        if (raw == null) return null
        return try {
            JSONObject(raw)
        } catch (e: Exception) {
            null
        }
    }

    private fun loadOps(p: SharedPreferences): ArrayList<JSONObject> {
        val out = ArrayList<JSONObject>()
        try {
            val arr = JSONArray(p.getString(PENDING, "[]"))
            for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i)
                if (o != null) out.add(o)
            }
        } catch (e: Exception) {
        }
        return out
    }

    private fun opsArray(ops: List<JSONObject>): JSONArray {
        val arr = JSONArray()
        ops.forEach { arr.put(it) }
        return arr
    }

    private fun logical(ms: Long, cutoff: Int): Calendar = Calendar.getInstance().apply {
        timeInMillis = ms
        if (get(Calendar.HOUR_OF_DAY) < cutoff) add(Calendar.DAY_OF_YEAR, -1)
    }

    private fun nextDayStart(now: Long, cutoff: Int): Long = Calendar.getInstance().apply {
        timeInMillis = now
        if (get(Calendar.HOUR_OF_DAY) >= cutoff) add(Calendar.DAY_OF_YEAR, 1)
        set(Calendar.HOUR_OF_DAY, cutoff)
        set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    private fun dev(p: SharedPreferences): String {
        val have = p.getString(DEV, null)
        if (have != null) return have
        val made = "tile" + UUID.randomUUID().toString().replace("-", "").take(8)
        p.edit().putString(DEV, made).commit()
        return made
    }

    private fun fmtLiters(ml: Int, dec: String): String {
        val raw = String.format(Locale.ROOT, "%.2f", ml / 1000.0).trimEnd('0').trimEnd('.')
        return raw.replace(".", dec)
    }

    private fun fmtOz(ml: Int): String = "${(ml / OZ_ML).roundToInt()} oz"

    @Synchronized
    fun saveBase(ctx: Context, map: Map<*, *>) {
        prefs(ctx).edit().putString(BASE, jsonOf(map).toString()).commit()
    }

    @Synchronized
    fun read(ctx: Context): NutriTileState {
        val p = prefs(ctx)
        val base = parseObject(p.getString(BASE, null))
        val now = System.currentTimeMillis()
        val cutoff = base?.optInt("cutoff", 0) ?: 0
        val fresh = max(nextDayStart(now, cutoff) - now, 0L) + 60_000L
        if (base == null) return NutriTileState(false, null, null, null, "0", fresh)
        val dec = base.optString("dec", ".").ifEmpty { "." }
        val today = dayStamp(logical(now, cutoff))
        val sameDay = base.optString("day", "") == today
        val cutoffMin = now - 2 * DAY_MS
        val ops = loadOps(p).filter {
            it.optLong("at", 0L) >= cutoffMin && dayStamp(logical(it.optLong("at", 0L), cutoff)) == today
        }
        val frames = base.optJSONObject("frames")
        val n = frames?.optInt("n", 0) ?: 0
        val key = frames?.optString("key", "0") ?: "0"

        fun frameOf(level: Float): Int = if (frames != null && n > 0) (level * n).roundToInt() else -1

        var water: NutriPart? = null
        val w = base.optJSONObject("water")
        if (w != null) {
            val goal = w.optInt("goal", 0)
            var ml = if (sameDay) w.optInt("ml", 0) else 0
            for (o in ops) if (o.optString("t") == "water") ml += o.optInt("ml", 0)
            val level = if (goal > 0) (ml.toFloat() / goal).coerceIn(0f, 1f) else 0f
            val oz = w.optString("mode", "L") == "oz"
            water = NutriPart(
                value = if (oz) fmtOz(ml) else "${fmtLiters(ml, dec)} L",
                goalText = if (oz) "/ ${fmtOz(goal)}" else "/ ${fmtLiters(goal, dec)} L",
                done = goal > 0 && ml >= goal,
                frame = frameOf(level),
                prefix = frames?.optString("water", "")?.ifEmpty { null }
            )
        }

        var protein: NutriPart? = null
        var shakeG: Int? = null
        val pr = base.optJSONObject("protein")
        if (pr != null) {
            val goal = pr.optInt("goal", 0)
            var g = if (sameDay) pr.optInt("g", 0) else 0
            val shake = pr.optJSONObject("shake")
            if (shake != null) {
                shakeG = shake.optInt("g", 0)
                val id = shake.optString("id", "")
                for (o in ops) if (o.optString("t") == "shake" && o.optString("food") == id) g += shake.optInt("g", 0)
            }
            val level = if (goal > 0) (g.toFloat() / goal).coerceIn(0f, 1f) else 0f
            protein = NutriPart(
                value = "$g g",
                goalText = "/ $goal g",
                done = goal > 0 && g >= goal,
                frame = frameOf(level),
                prefix = frames?.optString("protein", "")?.ifEmpty { null }
            )
        }

        val on = base.optBoolean("on", false) && (water != null || protein != null)
        return NutriTileState(on, water, protein, shakeG, key, fresh)
    }

    @Synchronized
    fun click(ctx: Context, id: String): Boolean {
        if (!id.startsWith("add_")) return false
        val stamp = id.substringAfter(':', "").toLongOrNull() ?: return false
        val p = prefs(ctx)
        if (p.getLong(STAMP, 0L) == stamp) return false
        p.edit().putLong(STAMP, stamp).commit()
        val kind = id.removePrefix("add_").substringBefore(':')
        if (kind != "water" && kind != "shake") return false
        tap(ctx, kind, false)
        return true
    }

    @Synchronized
    fun tap(ctx: Context, kind: String, refresh: Boolean = true) {
        val p = prefs(ctx)
        val base = parseObject(p.getString(BASE, null)) ?: return
        val now = System.currentTimeMillis()
        val op = JSONObject()
        if (kind == "water") {
            val step = base.optJSONObject("water")?.optInt("step", 0) ?: 0
            if (step <= 0) return
            op.put("t", "water")
            op.put("ml", step)
        } else {
            val shake = base.optJSONObject("protein")?.optJSONObject("shake") ?: return
            op.put("t", "shake")
            op.put("food", shake.optString("id", ""))
        }
        val device = dev(p)
        val seq = p.getLong(SEQ, 0L) + 1L
        op.put("id", "$device-$now-$seq")
        op.put("at", now)
        val ops = loadOps(p).filter { it.optLong("at", 0L) >= now - 2 * DAY_MS }.toMutableList()
        ops.add(op)
        p.edit().putString(PENDING, opsArray(ops).toString()).putLong(SEQ, seq).commit()
        send(ctx, device, ops, now)
        buzz(ctx)
        if (refresh) requestUpdate(ctx)
        WearSurfaces.tilePending()
    }

    private fun send(ctx: Context, device: String, ops: List<JSONObject>, now: Long) {
        try {
            val json = JSONObject()
                .put("v", 1)
                .put("kind", "intake")
                .put("dev", device)
                .put("rev", 0)
                .put("at", now)
                .put("ops", opsArray(ops))
                .toString()
            PeerBridge.sendRaw(ctx.applicationContext, "/gm/peer", json)
        } catch (e: Exception) {
        }
    }

    @Suppress("DEPRECATION")
    private fun buzz(ctx: Context) {
        try {
            val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
            } else {
                ctx.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createOneShot(20, VibrationEffect.DEFAULT_AMPLITUDE))
            } else {
                vibrator.vibrate(20L)
            }
        } catch (e: Exception) {
        }
    }

    @Synchronized
    fun take(ctx: Context): List<Map<String, Any>> {
        val p = prefs(ctx)
        val out = ArrayList<Map<String, Any>>()
        for (o in loadOps(p)) {
            val m = HashMap<String, Any>()
            m["id"] = o.optString("id", "")
            m["t"] = o.optString("t", "")
            m["at"] = o.optLong("at", 0L)
            if (o.has("ml")) m["ml"] = o.optInt("ml", 0)
            if (o.has("food")) m["food"] = o.optString("food", "")
            out.add(m)
        }
        p.edit().putString(PENDING, "[]").commit()
        return out
    }

    @Synchronized
    fun onPeerData(ctx: Context, data: String) {
        if (!data.contains("\"nutri\"")) return
        val root = JSONObject(data)
        if (root.optString("kind", "") != "nutri") return
        val view = root.optJSONObject("view") ?: return
        val p = prefs(ctx)
        val old = parseObject(p.getString(BASE, null))

        val waterNode = view.optJSONObject("water")
        val water: Any = if (waterNode != null) {
            JSONObject()
                .put("ml", waterNode.optInt("ml", 0))
                .put("goal", waterNode.optInt("goal", 0))
                .put("step", waterNode.optInt("glass", 0))
                .put("mode", if (view.optBoolean("imperial", false)) "oz" else "L")
        } else {
            JSONObject.NULL
        }

        val totals = view.optJSONObject("totals")
        val protein: Any = if (totals != null) {
            val s = view.optJSONArray("shakes")?.optJSONObject(0)
            val shake: Any = if (s != null) {
                JSONObject()
                    .put("id", s.optString("id", ""))
                    .put("name", s.optString("name", ""))
                    .put("g", Math.round(s.optDouble("protein", 0.0)).toInt())
            } else {
                JSONObject.NULL
            }
            JSONObject()
                .put("g", totals.optInt("protein", 0))
                .put("goal", totals.optInt("proteinGoal", 0))
                .put("shake", shake)
        } else {
            JSONObject.NULL
        }

        val next = JSONObject()
            .put("on", water !== JSONObject.NULL || protein !== JSONObject.NULL)
            .put("day", view.optString("day", ""))
            .put("cutoff", old?.optInt("cutoff", 0) ?: 0)
            .put("dec", old?.optString("dec", ".") ?: ".")
            .put("water", water)
            .put("protein", protein)
            .put("frames", old?.opt("frames") ?: JSONObject.NULL)

        val acked = HashSet<String>()
        val ackArr = view.optJSONArray("acked")
        if (ackArr != null) for (i in 0 until ackArr.length()) acked.add(ackArr.optString(i, ""))
        val ops = loadOps(p).filter { !acked.contains(it.optString("id", "")) }

        p.edit()
            .putString(BASE, next.toString())
            .putString(PENDING, opsArray(ops).toString())
            .commit()
        requestUpdate(ctx)
    }

    fun requestUpdate(ctx: Context) {
        try {
            TileService.getUpdater(ctx.applicationContext).requestUpdate(NutritionTileService::class.java)
        } catch (e: Throwable) {
        }
    }
}
