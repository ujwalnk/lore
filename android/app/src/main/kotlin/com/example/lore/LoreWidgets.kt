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
import android.graphics.Paint
import android.graphics.Shader
import android.net.Uri
import android.view.KeyEvent
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

abstract class LoreWidget(private val layout: Int, private val corner: Float) : HomeWidgetProvider() {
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

        val art = cover(text("lore_cover"))
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, layout)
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

    // Square, scaled down (RemoteViews limits bitmap size) and with rounded corners.
    private fun cover(path: String): Bitmap? {
        if (path.isEmpty()) return null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        var sample = 1
        while (bounds.outHeight / sample > 480) sample *= 2
        val source = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
            ?: return null
        val side = minOf(source.width, source.height)
        val square = Bitmap.createBitmap(source, (source.width - side) / 2, (source.height - side) / 2, side, side)
        val out = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = BitmapShader(square, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
        }
        val radius = side * corner
        Canvas(out).drawRoundRect(0f, 0f, side.toFloat(), side.toFloat(), radius, radius, paint)
        return out
    }
}

class LoreWidgetSmall : LoreWidget(R.layout.lore_widget_small, 0f)
class LoreWidgetWide : LoreWidget(R.layout.lore_widget_wide, 0.12f)
