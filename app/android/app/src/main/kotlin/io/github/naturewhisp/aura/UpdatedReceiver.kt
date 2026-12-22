package io.github.naturewhisp.aura

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import java.io.File

/**
 * Segnaposto di un'installazione avviata da A.U.R.A. Sopravvive alla chiusura del processo: dice alla versione
 * nuova che l'aggiornamento non è stato fatto a mano.
 */
class UpdateMarker(filesDir: File) {
    private val file = File(File(filesDir, ModelSpec.UPDATES), NAME)

    /** Se non si riesce a scriverlo manca solo la notifica: non è un motivo per non aggiornare. */
    fun write() {
        runCatching { file.createNewFile() }
    }

    fun clear() {
        file.delete()
    }

    /** Lo toglie se nessuna installazione è in corso o aspetta la conferma. */
    fun clearIfIdle() {
        if (!UpdateInstallState.isBusy) clear()
    }

    /**
     * Dopo un esito di Android già passato a [UpdateInstallState]. Il successo può arrivare alla versione nuova
     * prima di [UpdatedReceiver], a cui il segnaposto serve ancora.
     */
    fun onResult(status: Int) {
        if (status != PackageInstaller.STATUS_SUCCESS) clearIfIdle()
    }

    /** Vero se va mostrata la notifica: aggiornamento avviato da A.U.R.A. e app non già in vista. */
    fun takeForNotice(isForeground: Boolean): Boolean = file.delete() && !isForeground

    companion object {
        const val NAME = "installing"
    }
}

/** Nella versione nuova: se Android non riapre l'app da solo, una notifica permette di farlo. */
class UpdatedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        if (!UpdateMarker(context.filesDir).takeForNotice(MainActivity.isInForeground)) return
        val notifications = context.getSystemService(NotificationManager::class.java)
        notifications.createNotificationChannel(
            NotificationChannel(CHANNEL, "Aggiornamenti", NotificationManager.IMPORTANCE_DEFAULT),
        )
        // Senza il permesso per le notifiche Android la scarta in silenzio.
        notifications.notify(
            AppNotifications.UPDATED,
            Notification.Builder(context, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle("A.U.R.A.")
                .setContentText(TEXT)
                .setStyle(Notification.BigTextStyle().bigText(TEXT))
                .setAutoCancel(true)
                .setContentIntent(AppNotifications.openApp(context))
                .build(),
        )
    }

    private companion object {
        const val CHANNEL = "app-update"
        const val TEXT = "A.U.R.A. è stata aggiornata: toccala per riaprirla"
    }
}
