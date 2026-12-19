package com.gymmane.app

import android.graphics.BitmapFactory
import androidx.concurrent.futures.CallbackToFutureAdapter
import androidx.wear.protolayout.ActionBuilders
import androidx.wear.protolayout.ColorBuilders.argb
import androidx.wear.protolayout.DimensionBuilders.dp
import androidx.wear.protolayout.DimensionBuilders.expand
import androidx.wear.protolayout.DimensionBuilders.sp
import androidx.wear.protolayout.DimensionBuilders.wrap
import androidx.wear.protolayout.LayoutElementBuilders
import androidx.wear.protolayout.ModifiersBuilders
import androidx.wear.protolayout.ResourceBuilders
import androidx.wear.protolayout.TimelineBuilders
import androidx.wear.tiles.RequestBuilders
import androidx.wear.tiles.TileBuilders
import androidx.wear.tiles.TileService
import com.google.common.util.concurrent.ListenableFuture
import java.io.File

class NutritionTileService : TileService() {
    private val ink = 0xFF0A0A0A.toInt()
    private val white = 0xFFFFFFFF.toInt()
    private val grey = 0xFF9A9A9A.toInt()
    private val sage = 0xFF8FA377.toInt()
    private val blue = 0xFF7FA8C9.toInt()
    private val tan = 0xFFD9A184.toInt()
    private val imageHeight = 52f

    override fun onTileRequest(requestParams: RequestBuilders.TileRequest): ListenableFuture<TileBuilders.Tile> =
        CallbackToFutureAdapter.getFuture { completer ->
            try {
                val clicked: String? = try {
                    requestParams.currentState.lastClickableId
                } catch (e: Exception) {
                    null
                }
                if (!clicked.isNullOrEmpty()) NutritionTileStore.click(this, clicked)
                val state = NutritionTileStore.read(this)
                val stamp = System.currentTimeMillis()
                val tile = TileBuilders.Tile.Builder()
                    .setResourcesVersion(versionOf(state))
                    .setFreshnessIntervalMillis(state.freshMs)
                    .setTileTimeline(TimelineBuilders.Timeline.fromLayoutElement(layout(state, stamp)))
                    .build()
                completer.set(tile)
            } catch (e: Throwable) {
                completer.setException(e)
            }
            "gymmane-nutri-tile"
        }

    override fun onTileResourcesRequest(
        requestParams: RequestBuilders.ResourcesRequest
    ): ListenableFuture<ResourceBuilders.Resources> =
        CallbackToFutureAdapter.getFuture { completer ->
            try {
                val version = requestParams.version
                val builder = ResourceBuilders.Resources.Builder().setVersion(version)
                val match = Regex("-w(-?\\d+)-p(-?\\d+)$").find(version)
                if (match != null) {
                    val state = NutritionTileStore.read(this)
                    addImage(builder, "water", state.water?.prefix, match.groupValues[1].toInt())
                    addImage(builder, "protein", state.protein?.prefix, match.groupValues[2].toInt())
                }
                completer.set(builder.build())
            } catch (e: Throwable) {
                completer.setException(e)
            }
            "gymmane-nutri-tile-resources"
        }

    private fun versionOf(state: NutriTileState): String =
        "${state.key.hashCode()}-w${state.water?.frame ?: -1}-p${state.protein?.frame ?: -1}"

    private fun addImage(builder: ResourceBuilders.Resources.Builder, id: String, prefix: String?, frame: Int) {
        if (prefix == null || frame < 0) return
        try {
            val file = File("$prefix$frame.png")
            if (!file.exists()) return
            val size = bounds(file.path) ?: return
            val image = ResourceBuilders.ImageResource.Builder()
                .setInlineResource(
                    ResourceBuilders.InlineImageResource.Builder()
                        .setData(file.readBytes())
                        .setWidthPx(size.first)
                        .setHeightPx(size.second)
                        .setFormat(ResourceBuilders.IMAGE_FORMAT_UNDEFINED)
                        .build()
                )
                .build()
            builder.addIdToImageMapping(id, image)
        } catch (e: Exception) {
        }
    }

    private fun bounds(path: String): Pair<Int, Int>? {
        val opts = BitmapFactory.Options()
        opts.inJustDecodeBounds = true
        BitmapFactory.decodeFile(path, opts)
        if (opts.outWidth <= 0 || opts.outHeight <= 0) return null
        return Pair(opts.outWidth, opts.outHeight)
    }

    private fun text(
        value: String,
        size: Float,
        color: Int,
        bold: Boolean,
        maxLines: Int = 1
    ): LayoutElementBuilders.Text =
        LayoutElementBuilders.Text.Builder()
            .setText(value)
            .setMaxLines(maxLines)
            .setOverflow(LayoutElementBuilders.TEXT_OVERFLOW_ELLIPSIZE_END)
            .setMultilineAlignment(LayoutElementBuilders.TEXT_ALIGN_CENTER)
            .setFontStyle(
                LayoutElementBuilders.FontStyle.Builder()
                    .setSize(sp(size))
                    .setColor(argb(color))
                    .setWeight(
                        if (bold) LayoutElementBuilders.FONT_WEIGHT_BOLD else LayoutElementBuilders.FONT_WEIGHT_MEDIUM
                    )
                    .build()
            )
            .build()

    private fun spacer(height: Float): LayoutElementBuilders.Spacer =
        LayoutElementBuilders.Spacer.Builder().setHeight(dp(height)).build()

    private fun gap(width: Float): LayoutElementBuilders.Spacer =
        LayoutElementBuilders.Spacer.Builder().setWidth(dp(width)).build()

    private fun open(id: String): ModifiersBuilders.Clickable =
        ModifiersBuilders.Clickable.Builder()
            .setId(id)
            .setOnClick(
                ActionBuilders.LaunchAction.Builder()
                    .setAndroidActivity(
                        ActionBuilders.AndroidActivity.Builder()
                            .setPackageName(packageName)
                            .setClassName(MainActivity::class.java.name)
                            .addKeyToExtraMapping(
                                "gymmane_open",
                                ActionBuilders.AndroidStringExtra.Builder().setValue("today").build()
                            )
                            .build()
                    )
                    .build()
            )
            .build()

    private fun add(id: String): ModifiersBuilders.Clickable =
        ModifiersBuilders.Clickable.Builder()
            .setId(id)
            .setOnClick(ActionBuilders.LoadAction.Builder().build())
            .build()

    private fun pill(label: String, color: Int, clickId: String): LayoutElementBuilders.Box =
        LayoutElementBuilders.Box.Builder()
            .setWidth(dp(58f))
            .setHeight(dp(28f))
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
            .setModifiers(
                ModifiersBuilders.Modifiers.Builder()
                    .setBackground(
                        ModifiersBuilders.Background.Builder()
                            .setColor(argb(color))
                            .setCorner(ModifiersBuilders.Corner.Builder().setRadius(dp(14f)).build())
                            .build()
                    )
                    .setClickable(add(clickId))
                    .build()
            )
            .addContent(text(label, 12f, ink, true))
            .build()

    private fun partColumn(
        id: String,
        part: NutriPart,
        pillLabel: String?,
        pillColor: Int,
        clickId: String
    ): LayoutElementBuilders.Column {
        val info = LayoutElementBuilders.Column.Builder()
            .setWidth(wrap())
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .setModifiers(ModifiersBuilders.Modifiers.Builder().setClickable(open("open_$id")).build())
        val prefix = part.prefix
        if (prefix != null && part.frame >= 0) {
            val path = "$prefix${part.frame}.png"
            val size = if (File(path).exists()) bounds(path) else null
            if (size != null) {
                info.addContent(
                    LayoutElementBuilders.Image.Builder()
                        .setResourceId(id)
                        .setWidth(dp(imageHeight * size.first / size.second))
                        .setHeight(dp(imageHeight))
                        .build()
                )
            }
        }
        info.addContent(text(part.value, 18f, if (part.done) sage else white, true))
        info.addContent(text(part.goalText, 11f, grey, false))

        val column = LayoutElementBuilders.Column.Builder()
            .setWidth(wrap())
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .addContent(info.build())
        if (pillLabel != null) {
            column.addContent(spacer(4f))
            column.addContent(pill(pillLabel, pillColor, clickId))
        }
        return column.build()
    }

    private fun layout(state: NutriTileState, stamp: Long): LayoutElementBuilders.LayoutElement {
        if (!state.on) {
            return LayoutElementBuilders.Box.Builder()
                .setWidth(expand())
                .setHeight(expand())
                .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
                .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
                .setModifiers(
                    ModifiersBuilders.Modifiers.Builder()
                        .setPadding(ModifiersBuilders.Padding.Builder().setAll(dp(28f)).build())
                        .setClickable(open("open_empty"))
                        .build()
                )
                .addContent(text(getString(R.string.tile_nutri_empty), 14f, grey, false, 3))
                .build()
        }

        val row = LayoutElementBuilders.Row.Builder()
            .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_TOP)
        val water = state.water
        val protein = state.protein
        if (water != null) {
            row.addContent(partColumn("water", water, getString(R.string.tile_nutri_glass), blue, "add_water:$stamp"))
        }
        if (water != null && protein != null) row.addContent(gap(10f))
        if (protein != null) {
            val g = state.shakeG
            row.addContent(
                partColumn("protein", protein, if (g != null) "+ $g g" else null, tan, "add_shake:$stamp")
            )
        }

        val column = LayoutElementBuilders.Column.Builder()
            .setWidth(wrap())
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .addContent(text(getString(R.string.tile_nutri_today), 12f, grey, false))
            .addContent(spacer(2f))
            .addContent(row.build())
            .build()

        return LayoutElementBuilders.Box.Builder()
            .setWidth(expand())
            .setHeight(expand())
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
            .addContent(column)
            .build()
    }
}
