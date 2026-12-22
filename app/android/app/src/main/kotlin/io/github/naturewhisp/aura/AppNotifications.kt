package io.github.naturewhisp.aura

import android.app.PendingIntent
import android.content.Context
import android.content.Intent

/** Identificativi delle notifiche: due avvisi con lo stesso numero si sostituirebbero. */
internal object AppNotifications {
    const val PROGRESS = 1
    const val UPDATED = 4
    private const val MODEL_RESULT = 2
    private const val UPDATE_RESULT = 3

    fun downloadResult(spec: ModelSpec) = if (spec.isUpdate) UPDATE_RESULT else MODEL_RESULT

    /** Apre A.U.R.A. o la riporta in primo piano. */
    fun openApp(context: Context): PendingIntent {
        val open = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE)
    }
}
