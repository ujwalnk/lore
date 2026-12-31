package com.example.lore

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.graphics.BitmapFactory
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

abstract class LoreWidget(private val layout: Int) : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        val uuid = widgetData.getString("lore_uuid", null)
        fun text(key: String) = widgetData.getString(key, "") ?: ""
        fun tap(host: String) = HomeWidgetLaunchIntent.getActivity(
            context, MainActivity::class.java,
            Uri.parse("lorewidget://$host?uuid=${uuid ?: ""}")
        )

        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, layout)
            views.setTextViewText(R.id.lore_title, if (uuid == null) "Open a book in Lore" else text("lore_title"))
            // Only the wide layout has these two; RemoteViews ignores missing ids.
            views.setTextViewText(R.id.lore_author, text("lore_author"))
            views.setTextViewText(R.id.lore_progress, text("lore_progress"))
            views.setTextViewText(R.id.lore_continue, "\u25B6 " + text("lore_action"))
            views.setViewVisibility(R.id.lore_continue, if (uuid == null) View.GONE else View.VISIBLE)
            views.setViewVisibility(
                R.id.lore_read,
                if (uuid != null && text("lore_has_text") == "true") View.VISIBLE else View.GONE
            )
            cover(text("lore_cover"))?.let { views.setImageViewBitmap(R.id.lore_cover, it) }
                ?: views.setImageViewResource(R.id.lore_cover, android.R.color.transparent)

            views.setOnClickPendingIntent(android.R.id.background, tap(if (uuid == null) "home" else "book"))
            views.setOnClickPendingIntent(R.id.lore_continue, tap("continue"))
            views.setOnClickPendingIntent(R.id.lore_read, tap("read"))
            appWidgetManager.updateAppWidget(id, views)
        }
    }

    // RemoteViews has a bitmap size limit, so decode a scaled-down copy.
    private fun cover(path: String) = if (path.isEmpty()) null else {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        var sample = 1
        while (bounds.outHeight / sample > 480) sample *= 2
        BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
    }
}

class LoreWidgetSmall : LoreWidget(R.layout.lore_widget_small)
class LoreWidgetWide : LoreWidget(R.layout.lore_widget_wide)
