package com.example.lore

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Shader
import android.os.Bundle
import android.net.Uri
import android.view.KeyEvent
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider

abstract class LoreWidget(private val layout: Int, private val wide: Boolean) : HomeWidgetProvider() {
    // The cover is cut to the space it fills, so redraw after a resize.
    override fun onAppWidgetOptionsChanged(
        context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int, newOptions: Bundle
    ) {
        onUpdate(context, appWidgetManager, intArrayOf(appWidgetId), HomeWidgetPlugin.getData(context))
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        fun text(key: String) = widgetData.getString(key, "") ?: ""
        val uuid = text("lore_uuid")
        val has = uuid.isNotEmpty()
        val playing = text("lore_playing") == "true"
        val percent = text("lore_progress")

        fun open(host: String) = HomeWidgetLaunchIntent.getActivity(
            context, MainActivity::class.java, Uri.parse("lorewidget://$host?uuid=$uuid")
        )

        // Same path as a headset button: controls playback without opening the app.
        fun media(code: Int): PendingIntent {
            val intent = Intent(Intent.ACTION_MEDIA_BUTTON)
                .setClassName(context, "com.ryanheise.audioservice.MediaButtonReceiver")
                .putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, code))
            return PendingIntent.getBroadcast(
                context, code, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, layout)
            val art = cover(context, appWidgetManager.getAppWidgetOptions(id), text("lore_cover"))
            views.setTextViewText(R.id.lore_title, if (has) text("lore_title") else "Play an audiobook in Lore")
            views.setTextViewText(R.id.lore_author, text("lore_author"))
            views.setTextViewText(R.id.lore_progress, percent)
            views.setViewVisibility(R.id.lore_progress, if (percent.isEmpty()) View.GONE else View.VISIBLE)
            views.setViewVisibility(R.id.lore_controls, if (has) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.lore_read, if (text("lore_has_text") == "true") View.VISIBLE else View.GONE)
            views.setImageViewResource(
                R.id.lore_play,
                if (playing) R.drawable.lore_ic_pause else R.drawable.lore_ic_play
            )
            views.setContentDescription(R.id.lore_play, if (playing) "Pause" else "Play")
            // Without a book the message gets the whole widget.
            views.setViewVisibility(if (wide) R.id.lore_cover_box else R.id.lore_cover, if (has) View.VISIBLE else View.GONE)
            if (art != null) views.setImageViewBitmap(R.id.lore_cover, art)
            else views.setImageViewResource(R.id.lore_cover, android.R.color.transparent)

            views.setOnClickPendingIntent(android.R.id.background, open(if (has) "listen" else "home"))
            views.setOnClickPendingIntent(R.id.lore_read, open("read"))
            views.setOnClickPendingIntent(R.id.lore_rewind, media(KeyEvent.KEYCODE_MEDIA_PREVIOUS))
            views.setOnClickPendingIntent(R.id.lore_play, media(KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
            views.setOnClickPendingIntent(R.id.lore_forward, media(KeyEvent.KEYCODE_MEDIA_NEXT))
            appWidgetManager.updateAppWidget(id, views)
        }
    }

    // Cropped to the shape of its slot, scaled down (RemoteViews limits bitmap size), rounded.
    private fun cover(context: Context, options: Bundle, path: String): Bitmap? {
        if (path.isEmpty()) return null
        // Portrait size of the widget in dp; the fallbacks cover launchers that report none.
        val width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH).takeIf { it > 0 } ?: if (wide) 320 else 160
        val height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT).takeIf { it > 0 } ?: 170
        // Matches the paddings, weights, title and control row in the layouts.
        val slotW = (if (wide) (width - 26) * 0.42f else width - 16f).coerceAtLeast(40f)
        val slotH = (if (wide) height - 16f else height - 80f).coerceAtLeast(40f)
        val scale = minOf(context.resources.displayMetrics.density, 480f / maxOf(slotW, slotH))
        val w = (slotW * scale).toInt()
        val h = (slotH * scale).toInt()

        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        var sample = 1
        while (bounds.outHeight / sample > 960) sample *= 2
        val source = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
            ?: return null
        val fill = maxOf(w.toFloat() / source.width, h.toFloat() / source.height)
        val out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply {
            shader = BitmapShader(source, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
                setLocalMatrix(Matrix().apply {
                    setScale(fill, fill)
                    postTranslate((w - source.width * fill) / 2, (h - source.height * fill) / 2)
                })
            }
        }
        val radius = 20 * scale
        Canvas(out).drawRoundRect(0f, 0f, w.toFloat(), h.toFloat(), radius, radius, paint)
        return out
    }
}

class LoreWidgetSmall : LoreWidget(R.layout.lore_widget_small, false)
class LoreWidgetWide : LoreWidget(R.layout.lore_widget_wide, true)
