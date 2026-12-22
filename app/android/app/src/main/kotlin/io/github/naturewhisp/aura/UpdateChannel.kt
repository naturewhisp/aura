package io.github.naturewhisp.aura

import android.content.Intent
import android.net.ConnectivityManager
import android.net.Uri
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** Canale `aura/update`: permesso, download e installazione dell'aggiornamento. */
class UpdateChannel(private val activity: MainActivity) : MethodChannel.MethodCallHandler {
    private val installer = UpdateInstaller(activity)

    init {
        queue.execute { installer.abandonStale() }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "canInstall" -> result.success(activity.packageManager.canRequestPackageInstalls())
            "requestPermission" -> {
                val settings = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${activity.packageName}"),
                )
                runCatching { activity.startActivity(settings) }
                result.success(null)
            }
            "install" -> {
                // Android chiude il processo: un download si fermerebbe e un'importazione andrebbe persa.
                if (ModelTransfer.isModelActive) {
                    return result.error(EngineException.BUSY, "È in corso un altro trasferimento.", null)
                }
                install(
                    call.argument<String>("fileName")!!,
                    call.argument<Number>("sizeBytes")!!.toLong(),
                    call.argument<String>("sha256")!!,
                )
                result.success(null)
            }
            "download" -> download(call, result)
            "cancelDownload" -> {
                ModelDownloadService.cancel(activity) { it.isUpdate }
                result.success(null)
            }
            "discard" -> discard(call.argument<String>("keepFileName"), result)
            "status" -> result.success(status(call))
            else -> result.notImplemented()
        }
    }

    /** Risponde subito: la copia prosegue e si segue con `status`. */
    private fun install(fileName: String, sizeBytes: Long, sha256: String) {
        if (!UpdateInstallState.begin(fileName)) return
        val apk = updateFile(activity.filesDir, fileName)
            ?: return installer.fail(EngineException.MODEL_MISSING)
        queue.execute { installer.install(apk, sizeBytes, sha256) }
    }

    private fun download(call: MethodCall, result: MethodChannel.Result) {
        val store = store(call) ?: return result.error(EngineException.DOWNLOAD, INVALID_NAME, null)
        UpdateInstallState.clearFailure(store.spec.fileName)
        if (store.isPresent) return result.success(null)
        val current = ModelDownloadService.current(activity)
        when (decideDownload(current?.fileName, current?.folder, store.spec)) {
            DownloadDecision.BUSY ->
                return result.error(EngineException.BUSY, "È in corso un altro download.", null)
            // Un lavoro appena fallito resta in elenco per un attimo: quello va richiesto da capo.
            DownloadDecision.ALREADY_RUNNING ->
                if (downloadState.phase != TransferPhase.FAILED) return result.success(null)
            DownloadDecision.REPLACE -> ModelDownloadService.cancel(activity) { true }
            DownloadDecision.START -> Unit
        }
        // Parte da solo a ogni avvio: senza questo controllo riempirebbe ogni volta il telefono.
        if (store.missingUpdateBytes() > 0) {
            return result.error(EngineException.NO_SPACE, "Spazio insufficiente per l'aggiornamento.", null)
        }
        if (ModelDownloadService.start(activity, store, allowMetered = false)) {
            result.success(null)
        } else {
            result.error(EngineException.DOWNLOAD, "Android non ha accettato il download.", null)
        }
    }

    /** Risponde a pulizia finita. Usa la coda delle installazioni: non toglie un APK mentre lo si copia. */
    private fun discard(keepFileName: String?, result: MethodChannel.Result) {
        if (keepFileName != null && !isPlainFileName(keepFileName)) {
            return result.error(EngineException.ENGINE, INVALID_NAME, null)
        }
        ModelDownloadService.cancel(activity) { it.isUpdate && it.fileName != keepFileName }
        queue.execute {
            ModelTransfer.discardUpdates(activity.filesDir, keepFileName)
            activity.runOnUiThread { result.success(null) }
        }
    }

    /** Non legge il contenuto dei file: l'impronta si controlla a fine download e installando. */
    private fun status(call: MethodCall): Map<String, Any?> {
        val store = store(call)
        val scheduled = ModelDownloadService.scheduled(activity)
        return updateStatus(
            fileName = call.argument<String>("fileName")!!,
            install = UpdateInstallState.phase,
            installFile = UpdateInstallState.fileName,
            installError = UpdateInstallState.errorCode,
            download = downloadState,
            isScheduled = store != null && scheduled?.isSameFile(store.spec) == true,
            isReady = store?.isPresent == true,
            savedBytes = store?.run { if (isPresent) spec.sizeBytes else partBytes } ?: 0,
            isModelActive = ModelTransfer.isModelActive,
            isModelScheduled = scheduled?.isUpdate == false,
            // Vero anche senza rete.
            isMetered = activity.getSystemService(ConnectivityManager::class.java).isActiveNetworkMetered,
        ) + ("missingBytes" to (store?.missingUpdateBytes() ?: 0L))
    }

    private val downloadState get() = ModelTransfer.state(ModelSpec.UPDATES)

    /** Null se il nome del file non è valido. */
    private fun store(call: MethodCall): ModelStore? {
        val fileName = call.argument<String>("fileName")!!
        if (!isPlainFileName(fileName)) return null
        val spec = ModelSpec(
            // Serve solo a scaricare.
            call.argument<String>("url").orEmpty(),
            fileName,
            call.argument<Number>("sizeBytes")!!.toLong(),
            call.argument<String>("sha256")!!,
            ModelSpec.UPDATES,
        )
        return ModelStore(activity.filesDir, activity.cacheDir, spec)
    }

    private companion object {
        const val INVALID_NAME = "Nome di file non valido."

        /** Non [ModelTransfer.queue]: un download di un modello la occupa anche per decine di minuti. */
        val queue = Executors.newSingleThreadExecutor { Thread(it, "aura-update") }
    }
}

/**
 * Stato da mostrare per [fileName]; quello di altri pacchetti si ignora.
 *
 * L'installazione, in corso o fallita, vince su tutto: dopo un fallimento il file è ancora pronto, ma va
 * mostrato l'errore finché `download` o `install` non lo cancellano. Poi vengono il trasferimento in corso,
 * il file pronto, il download fallito e infine l'attesa: a lavoro finito Android lo elenca ancora per un attimo.
 *
 * `waitsFor` dice che cosa blocca la prossima mossa. Un modello che aspetta la rete blocca solo il download, perché
 * occupa il posto; l'installazione invece chiude l'app e deve aspettare solo un trasferimento in corso.
 */
internal fun updateStatus(
    fileName: String,
    install: UpdateInstallState.Phase,
    installFile: String?,
    installError: String?,
    download: TransferState,
    isScheduled: Boolean,
    isReady: Boolean,
    savedBytes: Long,
    isModelActive: Boolean,
    isModelScheduled: Boolean,
    isMetered: Boolean,
): Map<String, Any?> {
    fun status(phase: String, bytes: Long = savedBytes, error: String? = null, waitsFor: String? = null) =
        mapOf("phase" to phase, "bytes" to bytes, "error" to error, "waitsFor" to waitsFor)

    val toInstall = if (isModelActive) "model" else null
    val toDownload = if (isModelActive || isModelScheduled) "model" else null

    if (installFile == fileName) {
        when (install) {
            UpdateInstallState.Phase.INSTALLING -> return status("installing")
            UpdateInstallState.Phase.NEEDS_CONFIRMATION -> return status("needsConfirmation", waitsFor = toInstall)
            UpdateInstallState.Phase.FAILED -> return status("failed", error = installError)
            UpdateInstallState.Phase.IDLE -> Unit
        }
    }
    val transfer = download.takeIf { it.fileName == fileName }
    return when {
        transfer?.phase?.isBusy == true -> status(transfer.phase.name.lowercase(), transfer.bytes)
        isReady -> status("ready", waitsFor = toInstall)
        transfer?.phase == TransferPhase.FAILED -> status("failed", error = transfer.errorCode, waitsFor = toDownload)
        isScheduled -> status("waiting", waitsFor = if (isMetered) "wifi" else null)
        else -> status("idle", waitsFor = toDownload)
    }
}
