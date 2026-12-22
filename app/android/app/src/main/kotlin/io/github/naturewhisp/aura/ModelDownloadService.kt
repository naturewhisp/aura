package io.github.naturewhisp.aura

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.PersistableBundle
import android.util.Log
import java.net.HttpURLConnection
import java.net.URL

/** Download di un file come trasferimento avviato dall'utente: continua in secondo piano con una notifica. */
class ModelDownloadService : JobService() {
    private var transfer: Transfers.Transfer? = null

    override fun onStartJob(params: JobParameters): Boolean {
        val spec = specOf(params.extras)
        val store = ModelStore(filesDir, cacheDir, spec)
        // Falso: il lavoro è già finito, perché nel frattempo è stato sostituito o annullato.
        val transfer = ModelTransfer.startJob(spec, store.partBytes) ?: return false
        this.transfer = transfer
        val notifications = getSystemService(NotificationManager::class.java)
        notifications.createNotificationChannel(
            NotificationChannel(CHANNEL, "Download", NotificationManager.IMPORTANCE_LOW),
        )
        setNotification(params, PROGRESS_ID, progress(store.partBytes, spec), JOB_END_NOTIFICATION_POLICY_REMOVE)

        var shown = 0L
        val network = params.network
        val task = ModelDownloader(
            store,
            open = { url: URL -> (network?.openConnection(url) ?: url.openConnection()) as HttpURLConnection },
            onBytes = { bytes ->
                if (transfer.progress(bytes) && bytes - shown >= NOTIFY_EVERY_BYTES) {
                    shown = bytes
                    notifications.notify(PROGRESS_ID, progress(bytes, spec))
                }
            },
            onVerify = { transfer.enter(TransferPhase.VERIFYING) },
        )
        transfer.onStop = task::stop
        ModelTransfer.queue.execute {
            val outcome = runCatching {
                ModelTransfer.writing(transfer) {
                    transfer.enter(TransferPhase.DOWNLOADING, store.partBytes)
                    Log.i(TAG, "download ${spec.folder} da byte=${store.partBytes}")
                    task.run()
                } ?: false
            }
            Log.i(TAG, "download ${spec.folder} esito=${outcome.fold({ it.toString() }, ::describe)}")
            outcome.fold({ transfer.enter(TransferPhase.IDLE) }, transfer::fail)
            if (outcome.getOrNull() == false) {
                // Lavoro fermato: è il sistema a decidere se riavviarlo.
                notifications.cancel(PROGRESS_ID)
            } else {
                // Se è stato sostituito all'ultimo momento, l'esito non interessa più.
                if (transfer.isCurrent) {
                    val text = resultText(spec, outcome.isSuccess)
                    notifications.notify(RESULT_ID, builder(text).setAutoCancel(true).build())
                }
                jobFinished(params, false)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        Log.i(TAG, "download fermato motivo=${params.stopReason}")
        transfer?.stop()
        return true
    }

    private fun describe(error: Throwable) = (error as? EngineException)?.code ?: error.javaClass.simpleName

    private fun progress(bytes: Long, spec: ModelSpec): Notification {
        val percent = (bytes * 100 / spec.sizeBytes).toInt()
        val label = if (spec.isUpdate) "Download dell'aggiornamento" else "Download"
        return builder("$label: $percent%").setProgress(100, percent, false).setOngoing(true).build()
    }

    private fun resultText(spec: ModelSpec, isSuccess: Boolean) = when {
        spec.isUpdate && isSuccess -> "Aggiornamento scaricato."
        spec.isUpdate -> "Aggiornamento interrotto: apri A.U.R.A. per riprovare."
        isSuccess -> "Download completato."
        else -> "Download interrotto: apri A.U.R.A. per riprovare."
    }

    private fun builder(text: String): Notification.Builder {
        val open = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("A.U.R.A.")
            .setContentText(text)
            .setOnlyAlertOnce(true)
            .setContentIntent(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
    }

    companion object {
        private const val TAG = "AURA"
        private const val CHANNEL = "model-download"
        private const val JOB_ID = 7001
        private const val PROGRESS_ID = 1
        private const val RESULT_ID = 2
        private const val NOTIFY_EVERY_BYTES = 32L shl 20

        private fun scheduler(context: Context) = context.getSystemService(JobScheduler::class.java)

        /** Chiede ad Android di avviare il trasferimento; va chiamato con l'app in primo piano. */
        fun start(context: Context, store: ModelStore, allowMetered: Boolean): Boolean {
            val spec = store.spec
            store.prepare()
            ModelTransfer.claim(spec, store.partBytes)
            val remainingBytes = (spec.sizeBytes - store.partBytes).coerceAtLeast(0)
            val network = NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            if (!allowMetered) network.addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
            val extras = PersistableBundle().apply {
                putString("url", spec.url)
                putString("fileName", spec.fileName)
                putLong("sizeBytes", spec.sizeBytes)
                putString("sha256", spec.sha256)
                putString("folder", spec.folder)
            }
            context.getSystemService(NotificationManager::class.java).cancel(RESULT_ID)
            val job = JobInfo.Builder(JOB_ID, ComponentName(context, ModelDownloadService::class.java))
                .setUserInitiated(true)
                .setRequiredNetwork(network.build())
                .setEstimatedNetworkBytes(remainingBytes, 0)
                .setExtras(extras)
                .build()
            return scheduler(context).schedule(job) == JobScheduler.RESULT_SUCCESS
        }

        /** File del lavoro affidato ad Android, in attesa o in corso, o null. */
        fun scheduled(context: Context): ModelSpec? = scheduler(context).getPendingJob(JOB_ID)?.extras?.let(::specOf)

        /** File che occupa il posto: quello in trasferimento oppure quello in attesa. */
        fun current(context: Context): ModelSpec? = ModelTransfer.active ?: scheduled(context)

        /** Annulla il download in attesa o in corso, se è tra quelli indicati. La parte scaricata resta. */
        fun cancel(context: Context, matches: (ModelSpec) -> Boolean) {
            if (scheduled(context)?.let(matches) == true) scheduler(context).cancel(JOB_ID)
            ModelTransfer.cancel(matches)
        }

        private fun specOf(extras: PersistableBundle) = ModelSpec(
            extras.getString("url")!!,
            extras.getString("fileName")!!,
            extras.getLong("sizeBytes"),
            extras.getString("sha256")!!,
            // Assente nei lavori creati da una versione precedente dell'app.
            extras.getString("folder") ?: ModelSpec.MODELS,
        )
    }
}
