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
                ModelTransfer.queue.execute { activity.run(call, result) { deleteModel(store) } }
            }
            else -> result.notImplemented()
        }
    }

    /** Ferma il download di questo file, non quello di un altro. */
    private fun cancelDownload(store: ModelStore) {
        val current = if (ModelTransfer.isBusy) ModelTransfer.fileName else ModelDownloadService.scheduledFile(activity)
        if (current == store.spec.fileName) ModelDownloadService.cancel(activity)
    }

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
        val own = ModelTransfer.fileName == store.spec.fileName
        val transferring = own && ModelTransfer.isBusy
        val waiting = !ModelTransfer.isBusy && ModelDownloadService.scheduledFile(activity) == store.spec.fileName
        return mapOf(
            "androidVersion" to Build.VERSION.RELEASE,
            "ramBytes" to memory.advertisedMem,
            "freeBytes" to activity.filesDir.usableSpace,
            "hasOpenCl" to hasOpenCl,
            "metered" to activity.getSystemService(ConnectivityManager::class.java).isActiveNetworkMetered,
            "present" to store.isPresent,
            "bytes" to if (transferring) ModelTransfer.bytes else store.partBytes,
            "phase" to when {
                waiting -> "waiting"
                own -> ModelTransfer.phase.name.lowercase()
                else -> "idle"
            },
            "error" to if (own) ModelTransfer.errorCode else null,
            "canDeleteOriginal" to (importedFrom != null),
        )
    }

    private fun download(store: ModelStore, allowMetered: Boolean, result: MethodChannel.Result) {
        val other = if (ModelTransfer.isBusy) ModelTransfer.fileName else ModelDownloadService.scheduledFile(activity)
        if (other != null && other != store.spec.fileName) {
            // Un solo lavoro alla volta: il nuovo prenderebbe il posto di quello in attesa.
            return result.error(EngineException.BUSY, "È in corso un altro download.", null)
        }
        if (ModelTransfer.isBusy) return result.success(null)
        // Senza questo permesso il download funziona lo stesso, ma senza notifica.
        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATIONS_REQUEST)
        store.prepare()
        ModelTransfer.enter(ModelTransfer.Phase.IDLE, store.partBytes, store.spec.fileName)
        val remaining = (store.spec.sizeBytes - store.partBytes).coerceAtLeast(0)
        if (ModelDownloadService.schedule(activity, store.spec, remaining, allowMetered)) {
            result.success(null)
        } else {
            result.error(EngineException.DOWNLOAD, "Android non ha accettato il download.", null)
        }
    }

    private fun pick(store: ModelStore, result: MethodChannel.Result) {
        if (pendingImport != null || ModelTransfer.isBusy) return result.success(false)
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
        ModelDownloadService.cancel(activity)
        importedFrom = null
        val resolver = activity.applicationContext.contentResolver
        ModelTransfer.queue.execute {
            ModelTransfer.enter(ModelTransfer.Phase.IMPORTING, 0, store.spec.fileName)
            val outcome = runCatching {
                val input = resolver.openInputStream(uri)
                    ?: throw EngineException(EngineException.MODEL_MISSING, "Il file scelto non si apre.")
                input.use { store.import(it) { bytes -> ModelTransfer.bytes = bytes } }
                if (supportsDelete(uri)) importedFrom = uri
            }
            val error = outcome.exceptionOrNull()
            Log.i("AURA", "import esito=${error?.let { (it as? EngineException)?.code ?: it.javaClass.simpleName } ?: "ok"}")
            outcome.fold({ ModelTransfer.enter(ModelTransfer.Phase.IDLE, 0) }, ModelTransfer::fail)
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
