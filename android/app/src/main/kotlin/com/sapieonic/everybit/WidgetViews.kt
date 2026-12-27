package com.sapieonic.everybit

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.format.DateFormat
import android.util.SizeF
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Date

/** Turns a [WidgetState] into something the home screen can draw. */
class WidgetViews(private val context: Context, private val state: WidgetState) {
    /** One drawing for each size the home screen may give it, such as upright and sideways. */
    fun forWidget(options: Bundle): RemoteViews {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            @Suppress("DEPRECATION")
            val sizes = options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
            if (!sizes.isNullOrEmpty()) {
                return RemoteViews(sizes.take(MAX_SIZES).associateWith { forSize(it.width, it.height) })
            }
        }
        fun size(name: String, otherwise: Int) =
            options.getInt(name).let { if (it > 0) it else otherwise }.toFloat()
        val upright = forSize(
            size(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, DEFAULT_WIDTH),
            size(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, DEFAULT_HEIGHT),
        )
        val sideways = forSize(
            size(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, DEFAULT_WIDTH),
            size(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, DEFAULT_HEIGHT),
        )
        return RemoteViews(sideways, upright)
    }

    /**
     * Shows as much as fits. Larger text needs more room, so it counts as a
     * smaller widget.
     */
    fun forSize(width: Float, height: Float): RemoteViews {
        val scale = maxOf(1f, context.resources.configuration.fontScale)
        val w = width / scale - PADDING
        val h = height / scale - PADDING
        val content = state.content
        return when {
            content == null -> message(state.note?.text ?: context.getString(R.string.widget_empty))
            h >= HEADING + BUTTON * (if (w < NARROW) 2 else 1) -> large(content, w, h)
            // There is no room for anything beside these.
            state.note?.isProblem == true -> message(state.note.text)
            else -> small(content, w, h)
        }.also { it.setOnClickPendingIntent(android.R.id.background, open("today")) }
    }

    private fun message(text: String) = views(R.layout.widget_message).apply {
        setTextViewText(R.id.widget_text, text)
    }

    /** One row of buttons, with a line of text above it if there is room. */
    private fun small(content: WidgetState.Content, w: Float, h: Float) = views(R.layout.widget_small).apply {
        val note = state.note
        val hasLine = h >= TILE + LINE
        show(R.id.widget_text, hasLine)
        setTextViewText(R.id.widget_text, note?.text ?: content.numbers.joinToString(" · ") { "${it.label} ${it.value}" })
        val tall = if (hasLine) h - LINE else h

        // Last comes Add, or in its place the message if the line above can't
        // show it. In the narrowest widget only one of them all fits.
        val last = when {
            note != null && !hasLine -> noteTile(note, tall)
            note?.undo != null -> pill(R.string.widget_undo, tap(EverybitWidget.ACTION_UNDO, note.undo))
            else -> addPill(short = w < NARROW)
        }
        val alone = w < TWO_TILES
        val usuals = if (alone && note != null) 0 else ((w - PILL) / BUTTON_WIDTH).toInt().coerceIn(1, 4)
        removeAllViews(R.id.widget_buttons)
        for (b in content.buttons.take(usuals)) addView(R.id.widget_buttons, button(b, tall))
        if (!alone || note != null || content.buttons.isEmpty()) addView(R.id.widget_buttons, last)
    }

    private fun large(content: WidgetState.Content, w: Float, h: Float) = views(R.layout.widget_large).apply {
        // A message takes the place of the heading, so nothing else moves.
        val note = state.note
        show(R.id.widget_heading, note == null)
        show(R.id.widget_note_text, note != null)
        val synced = content.syncedAt?.let { context.getString(R.string.widget_synced, whenSynced(it)) }
        show(R.id.widget_synced, synced != null)
        setTextViewText(R.id.widget_synced, synced)
        setTextViewText(R.id.widget_note_text, note?.text)
        // A narrow widget has no room for a button beside its heading. There it
        // goes below the others.
        val narrow = w < NARROW
        removeAllViews(R.id.widget_action)
        val action = if (note?.undo == null) {
            if (note == null || narrow) addPill() else null
        } else {
            pill(R.string.widget_undo, tap(EverybitWidget.ACTION_UNDO, note.undo))
        }
        if (!narrow && action != null) addView(R.id.widget_action, action)

        // First a row of each, then the rest of the buttons, then more numbers.
        val numberColumns = (w / NUMBER_WIDTH).toInt().coerceIn(1, 3)
        val numberRows = content.numbers.chunked(numberColumns)
        val fitting = (w / BUTTON_WIDTH).toInt().coerceIn(1, 4)
        val usuals = content.buttons.size
        val below = if (narrow) 1 else 0
        var buttonRows = minOf(1, usuals)
        var shownNumberRows = 0
        var left = h - HEADING - (buttonRows + below) * BUTTON
        if (numberRows.isNotEmpty() && left >= NUMBER) {
            shownNumberRows = 1
            left -= NUMBER
        }
        while (buttonRows * fitting < usuals && left >= BUTTON) {
            buttonRows++
            left -= BUTTON
        }
        while (shownNumberRows < numberRows.size && left >= NUMBER) {
            shownNumberRows++
            left -= NUMBER
        }
        // Two and two are easier to read than four in a row.
        if (buttonRows == 1 && minOf(fitting, usuals) > 2 && left >= BUTTON) {
            buttonRows = 2
            left -= BUTTON
        }

        removeAllViews(R.id.widget_numbers)
        for (row in numberRows.take(shownNumberRows)) {
            addRow(R.id.widget_numbers, R.layout.widget_number_row, row.map { number(it) }, numberColumns)
        }
        removeAllViews(R.id.widget_buttons)
        if (buttonRows > 0) {
            val columns = minOf(fitting, (usuals + buttonRows - 1) / buttonRows)
            val tall = TILE + left / (buttonRows + below)
            for (row in content.buttons.chunked(columns).take(buttonRows)) {
                addRow(R.id.widget_buttons, R.layout.widget_button_row, row.map { button(it, tall) }, columns)
            }
        }
        if (narrow && action != null) {
            addRow(R.id.widget_buttons, R.layout.widget_button_row, listOf(action), 1)
        }
    }

    private fun RemoteViews.addRow(parent: Int, layout: Int, cells: List<RemoteViews>, columns: Int) {
        val row = views(layout)
        row.removeAllViews(R.id.widget_row)
        for (cell in cells) row.addView(R.id.widget_row, cell)
        // Keeps the columns lined up.
        repeat(columns - cells.size) { row.addView(R.id.widget_row, views(R.layout.widget_gap)) }
        addView(parent, row)
    }

    private fun number(n: DayNumber) = views(R.layout.widget_number).apply {
        setTextViewText(R.id.widget_label, n.label)
        setTextViewText(R.id.widget_value, n.value)
        if (n.isEmpty) {
            setContentDescription(R.id.widget_value, context.getString(R.string.widget_nothing_yet))
        }
    }

    private fun button(b: LogButton, height: Float) = tile(
        b.title,
        b.detail,
        context.getString(R.string.widget_log, b.title, b.detail),
        tap(EverybitWidget.ACTION_LOG, b.code),
        height,
    )

    private fun noteTile(note: Note, height: Float): RemoteViews {
        if (note.undo == null) return tile(note.text, null, note.text, open("today"), height)
        val undo = context.getString(R.string.widget_undo)
        return tile(undo, note.text, "$undo. ${note.text}", tap(EverybitWidget.ACTION_UNDO, note.undo), height)
    }

    private fun tile(title: String, detail: String?, description: String, onClick: PendingIntent, height: Float) =
        views(R.layout.widget_tile).apply {
            setTextViewText(R.id.widget_title, title)
            // One long word would be cut in the middle.
            val lines = if (height >= TILE + LINE && ' ' in title.trim()) 2 else 1
            setInt(R.id.widget_title, "setMaxLines", lines)
            show(R.id.widget_detail, detail != null && height >= TWO_LINES)
            setTextViewText(R.id.widget_detail, detail)
            setContentDescription(R.id.widget_tile, description)
            setOnClickPendingIntent(R.id.widget_tile, onClick)
        }

    private fun addPill(short: Boolean = false) = pill(R.string.widget_add, open("add")).apply {
        if (short) {
            setTextViewText(R.id.widget_pill, "+")
            setTextViewTextSize(R.id.widget_pill, TypedValue.COMPLEX_UNIT_SP, 22f)
            setContentDescription(R.id.widget_pill, context.getString(R.string.widget_add))
        }
    }

    private fun pill(label: Int, onClick: PendingIntent) = views(R.layout.widget_pill).apply {
        setTextViewText(R.id.widget_pill, context.getString(label))
        setOnClickPendingIntent(R.id.widget_pill, onClick)
    }

    /** "15:40", or "24 Dec" when that was not today. */
    private fun whenSynced(at: Instant): String {
        val zone = ZoneId.systemDefault()
        val date = Date.from(at)
        return if (at.atZone(zone).toLocalDate() == LocalDate.now(zone)) {
            DateFormat.getTimeFormat(context).format(date)
        } else {
            DateFormat.format("d MMM", date).toString()
        }
    }

    /** One of the links in HomeScreenTarget, in lib/domain/home_screen.dart. */
    private fun open(target: String): PendingIntent =
        HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, Uri.parse("everybit://open/$target"))

    private fun tap(action: String, what: String): PendingIntent = PendingIntent.getBroadcast(
        context,
        0,
        Intent(context, EverybitWidget::class.java).setAction(action).setData(Uri.fromParts("tap", what, null)),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun views(layout: Int) = RemoteViews(context.packageName, layout)

    private fun RemoteViews.show(id: Int, visible: Boolean) =
        setViewVisibility(id, if (visible) View.VISIBLE else View.GONE)

    /** All in dp, at normal text size. They follow the layouts in res/layout. */
    private companion object {
        /** The most that Android accepts. */
        const val MAX_SIZES = 16
        const val DEFAULT_WIDTH = 250
        const val DEFAULT_HEIGHT = 110
        const val PADDING = 20f
        const val HEADING = 48f
        const val NUMBER = 40f
        const val NUMBER_WIDTH = 96f

        /** The least a button needs to be easy to hit, and with the gap above it. */
        const val TILE = 48f
        const val BUTTON = TILE + 6f
        const val BUTTON_WIDTH = 74f
        const val TWO_TILES = 100f
        const val PILL = 48f
        const val LINE = 22f
        const val TWO_LINES = 36f

        /** Below this, a heading has no room for a button beside it. */
        const val NARROW = 160f
    }
}
