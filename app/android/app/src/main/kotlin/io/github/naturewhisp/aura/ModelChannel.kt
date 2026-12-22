package io.github.naturewhisp.aura

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Canale `aura/model`: requisiti del telefono e gestione del file del modello. */
class ModelChannel(private val activity: MainActivity) : MethodChannel.MethodCallHandler {
    private var pendingImport: Pair<MethodChannel.Result, ModelStore>? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(status(store(call)))
            "nanoStatus" -> activity.run(call, result) { nanoStatus() }
            "downloadNano" -> activity.run(call, result) { startNanoDownload() }
            "download" -> download(store(call), call.argument<Boolean>("allowMetered") == true, result)
            "pause" -> {
                cancelDownload(store(call))
                result.success(null)
            }
            "verify" -> {
                val store = store(call)
                activity.run(call, result) { store.verify() }
            }
            "import" -> pick(store(call), result)
            "deleteOriginal" -> result.success(deleteOriginal())
            "delete" -> {
                val store = store(call)
                cancelDownload(store)
                val delete = { activity.run(call, result) { deleteModel(store) } }
                // La coda serve ad aspettare i lavori sui modelli, non un aggiornamento di molti minuti.
                if (ModelTransfer.isUpdateWriting) delete() else ModelTransfer.queue.execute(delete)
            }
            else -> result.notImplemented()
        }
    }

    /** Ferma il download di questo file, non quello di un altro. */
    private fun cancelDownload(store: ModelStore) =
        ModelDownloadService.cancel(activity) { it.isSameFile(store.spec) }

    private fun store(call: MethodCall) = ModelStore(
        activity.filesDir,
        activity.cacheDir,
        ModelSpec(
            call.argument<String>("url")!!,
            call.argument<String>("fileName")!!,
            call.argument<Number>("sizeBytes")!!.toLong(),
            call.argument<String>("sha256")!!,
        ),
    )

    private fun status(store: ModelStore): Map<String, Any?> {
        val memory = ActivityManager.MemoryInfo()
        activity.getSystemService(ActivityManager::class.java).getMemoryInfo(memory)
        val state = ModelTransfer.state(ModelSpec.MODELS)
        val own = state.fileName == store.spec.fileName
        val waiting = ModelTransfer.active == null &&
            ModelDownloadService.scheduled(activity)?.isSameFile(store.spec) == true
        return mapOf(
            "androidVersion" to Build.VERSION.RELEASE,
            "ramBytes" to memory.advertisedMem,
            "freeBytes" to activity.filesDir.usableSpace,
            "hasOpenCl" to hasOpenCl,
            "metered" to activity.getSystemService(ConnectivityManager::class.java).isActiveNetworkMetered,
            "present" to store.isPresent,
            "bytes" to if (own && state.phase.isBusy) state.bytes else store.partBytes,
            "phase" to when {
                waiting -> "waiting"
                own -> state.phase.name.lowercase()
                else -> "idle"
            },
            "error" to if (own) state.errorCode else null,
            "canDeleteOriginal" to (importedFrom != null),
        )
    }

    private fun download(store: ModelStore, allowMetered: Boolean, result: MethodChannel.Result) {
        val current = ModelDownloadService.current(activity)
        when (decideDownload(current?.fileName, current?.folder, store.spec)) {
            // Un solo lavoro alla volta: il nuovo prenderebbe il posto di quello in attesa.
            DownloadDecision.BUSY ->
                return result.error(EngineException.BUSY, "È in corso un altro download.", null)
            // Se è solo in attesa si richiede da capo: può essere cambiata la rete ammessa.
            DownloadDecision.ALREADY_RUNNING -> if (ModelTransfer.active != null) return result.success(null)
            DownloadDecision.REPLACE -> ModelDownloadService.cancel(activity) { true }
            DownloadDecision.START -> Unit
        }
        // Senza questo permesso il download funziona lo stesso, ma senza notifica.
        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATIONS_REQUEST)
        if (ModelDownloadService.start(activity, store, allowMetered)) {
            result.success(null)
        } else {
            result.error(EngineException.DOWNLOAD, "Android non ha accettato il download.", null)
        }
    }

    private fun pick(store: ModelStore, result: MethodChannel.Result) {
        if (pendingImport != null || ModelTransfer.active?.isUpdate == false) return result.success(false)
        pendingImport = result to store
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
        @Suppress("DEPRECATION")
        activity.startActivityForResult(intent, IMPORT_REQUEST)
    }

    /** Risponde subito con la scelta dell'utente; la copia prosegue e si segue con `status`. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != IMPORT_REQUEST) return
        val (result, store) = pendingImport ?: return
        pendingImport = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) return result.success(false)
        ModelDownloadService.cancel(activity) { true }
        importedFrom = null
        val resolver = activity.applicationContext.contentResolver
        val transfer = ModelTransfer.claim(store.spec, 0, TransferPhase.IMPORTING)
        ModelTransfer.queue.execute {
            val outcome = runCatching {
                val input = resolver.openInputStream(uri)
                    ?: throw EngineException(EngineException.MODEL_MISSING, "Il file scelto non si apre.")
                input.use { store.import(it) { bytes -> transfer.progress(bytes) } }
                if (supportsDelete(uri)) importedFrom = uri
            }
            val error = outcome.exceptionOrNull()
            Log.i("AURA", "import esito=${error?.let { (it as? EngineException)?.code ?: it.javaClass.simpleName } ?: "ok"}")
            outcome.fold({ transfer.enter(TransferPhase.IDLE, 0) }, transfer::fail)
        }
        result.success(true)
    }

    private fun supportsDelete(uri: Uri): Boolean = runCatching {
        val columns = arrayOf(DocumentsContract.Document.COLUMN_FLAGS)
        activity.contentResolver.query(uri, columns, null, null, null)!!.use {
            it.moveToFirst() && it.getInt(0) and DocumentsContract.Document.FLAG_SUPPORTS_DELETE != 0
        }
    }.getOrDefault(false)

    /** Elimina il file importato dall'utente, solo dopo la sua conferma nell'interfaccia. */
    private fun deleteOriginal(): Boolean {
        val uri = importedFrom ?: return false
        importedFrom = null
        return runCatching { DocumentsContract.deleteDocument(activity.contentResolver, uri) }.getOrDefault(false)
    }

    private companion object {
        const val IMPORT_REQUEST = 7101
        const val NOTIFICATIONS_REQUEST = 7102

        @Volatile var importedFrom: Uri? = null

        /** LiteRT-LM usa la GPU tramite OpenCL: senza questa libreria E4B non parte. */
        val hasOpenCl by lazy { runCatching { System.loadLibrary("OpenCL") }.isSuccess }
    }
}
