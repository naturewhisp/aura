package io.github.naturewhisp.aura

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.util.Log
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/** Stato dell'installazione, unico per il processo e letto dall'interfaccia. */
object UpdateInstallState {
    enum class Phase { IDLE, INSTALLING, NEEDS_CONFIRMATION, FAILED }

    @Volatile var phase = Phase.IDLE
        private set

    @Volatile var errorCode: String? = null
        private set

    /** Pacchetto a cui si riferisce lo stato: un vecchio errore non vale per un file nuovo. */
    @Volatile var fileName: String? = null
        private set

    /** Gli esiti di altre sessioni (abbandonate) si ignorano. */
    @Volatile var sessionId: Int? = null

    /** Finestra di conferma di Android ancora da aprire. */
    @Volatile var confirmation: Intent? = null
        private set

    /** Presente solo mentre l'Activity è in primo piano. */
    @Volatile var onConfirmation: (() -> Unit)? = null

    val isBusy get() = phase == Phase.INSTALLING || phase == Phase.NEEDS_CONFIRMATION

    /**
     * Falso se un'installazione è già in corso. Una conferma già aperta e rimasta senza esito
     * (l'utente è uscito con il tasto Home) non blocca un nuovo tentativo.
     */
    @Synchronized
    fun begin(file: String): Boolean {
        if (phase == Phase.INSTALLING || confirmation != null) return false
        fileName = file
        sessionId = null
        errorCode = null
        phase = Phase.INSTALLING
        return true
    }

    /** Un nuovo download di [file] supera il fallimento precedente; un'installazione in corso resta. */
    @Synchronized
    fun clearFailure(file: String) {
        if (phase != Phase.FAILED || fileName != file) return
        phase = Phase.IDLE
        errorCode = null
    }

    @Synchronized
    fun fail(code: String) {
        // Chiude la sessione: gli esiti che Android manda ancora non riscrivono l'errore.
        sessionId = null
        confirmation = null
        errorCode = code
        phase = Phase.FAILED
    }

    /** Esito di Android per la sessione [id]. */
    @Synchronized
    fun onResult(id: Int, status: Int, intent: Intent?) {
        if (id != sessionId) return
        when {
            status == PackageInstaller.STATUS_SUCCESS -> {
                sessionId = null
                confirmation = null
                phase = Phase.IDLE
            }
            status != PackageInstaller.STATUS_PENDING_USER_ACTION -> fail(installFailureCode(status))
            intent == null -> fail(INSTALL_FAILED)
            else -> {
                confirmation = intent
                phase = Phase.NEEDS_CONFIRMATION
                onConfirmation?.invoke()
            }
        }
    }

    /** La finestra da aprire, una volta sola. */
    @Synchronized
    fun takeConfirmation(): Intent? = confirmation.also { confirmation = null }
}

private const val INSTALL_FAILED = "installFailed"

/** Copia [source] in [target] e lancia se dimensione o impronta non sono quelle dell'elenco firmato. */
fun copyVerified(source: InputStream, target: OutputStream, sizeBytes: Long, sha256: String) {
    var copied = 0L
    val hash = digest(source) { buffer, count, total ->
        if (total > sizeBytes) throw corruptUpdate()
        target.write(buffer, 0, count)
        copied = total
    }
    if (copied != sizeBytes || hash != sha256) throw corruptUpdate()
}

private fun corruptUpdate() = EngineException(
    EngineException.MODEL_CORRUPT,
    "Il file non è quello previsto, oppure è incompleto o alterato.",
)

fun installFailureCode(status: Int): String = when (status) {
    PackageInstaller.STATUS_FAILURE_ABORTED -> "declined"
    PackageInstaller.STATUS_FAILURE_BLOCKED -> "blocked"
    PackageInstaller.STATUS_FAILURE_INVALID,
    PackageInstaller.STATUS_FAILURE_CONFLICT,
    PackageInstaller.STATUS_FAILURE_INCOMPATIBLE,
    -> "rejected"
    PackageInstaller.STATUS_FAILURE_STORAGE -> EngineException.NO_SPACE
    else -> INSTALL_FAILED
}

/** File dentro `updates`, o null se [fileName] prova a uscirne. */
internal fun updateFile(filesDir: File, fileName: String): File? =
    if (isPlainFileName(fileName)) File(File(filesDir, ModelSpec.UPDATES), fileName) else null

/** Android non ha un errore dedicato allo spazio finito: si guarda il messaggio e lo spazio rimasto. */
internal fun isNoSpace(error: Throwable, usableBytes: Long, sizeBytes: Long): Boolean {
    if (error !is IOException) return false
    val message = error.message.orEmpty()
    return "ENOSPC" in message || "not enough space" in message || "Failed to allocate" in message ||
        usableBytes < sizeBytes
}

/** Installa un APK scaricato tramite una sessione di [PackageInstaller]. Da usare fuori dal thread principale. */
class UpdateInstaller(context: Context) {
    private val context = context.applicationContext
    private val installer get() = context.packageManager.packageInstaller
    private val marker = UpdateMarker(this.context.filesDir)

    fun install(apk: File, sizeBytes: Long, sha256: String) {
        var created: Int? = null
        try {
            if (!apk.isFile) return fail(EngineException.MODEL_MISSING)
            abandonStale()
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
                setAppPackageName(context.packageName)
                setSize(sizeBytes)
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
                setPackageSource(PackageInstaller.PACKAGE_SOURCE_OTHER)
            }
            val id = installer.createSession(params)
            created = id
            UpdateInstallState.sessionId = id
            val open = installer.openSession(id)
            apk.inputStream().use { source ->
                open.openWrite("base.apk", 0, sizeBytes).use { target ->
                    copyVerified(source, target, sizeBytes, sha256)
                    open.fsync(target)
                }
            }
            // Android rifiuta un PendingIntent immutabile: l'intent è esplicito, quindi resta sicuro.
            val result = PendingIntent.getBroadcast(
                context,
                id,
                Intent(context, UpdateInstallReceiver::class.java),
                PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            // Subito prima: con un'installazione silenziosa Android può chiudere il processo da un momento all'altro.
            marker.write()
            open.commit(result.intentSender)
            open.close()
        } catch (error: Exception) {
            // Prima di abbandonare, che libera i byte già copiati.
            val usable = context.filesDir.usableSpace
            // Per id: vale anche se la sessione è stata creata ma non si è aperta.
            created?.let { runCatching { installer.abandonSession(it) } }
            val code = (error as? EngineException)?.code
                ?: if (isNoSpace(error, usable, sizeBytes)) {
                    EngineException.NO_SPACE
                } else {
                    INSTALL_FAILED
                }
            // Solo il tipo: il messaggio di Android può contenere percorsi.
            Log.w("AURA", "installazione esito=$code tipo=${error.javaClass.simpleName}")
            fail(code)
        }
    }

    /** Registra il fallimento e toglie il segnaposto: un'installazione fatta poi a mano non deve notificare. */
    fun fail(code: String) {
        UpdateInstallState.fail(code)
        marker.clear()
    }

    /** Chiude le sessioni proprie che non servono più, per esempio rimaste da un avvio precedente. */
    fun abandonStale() {
        val current = UpdateInstallState.sessionId.takeIf { UpdateInstallState.isBusy }
        runCatching {
            installer.mySessions
                .filter { it.sessionId != current }
                .forEach { runCatching { installer.abandonSession(it.sessionId) } }
        }
    }
}

/** Riceve l'esito della sessione; non è esportato. */
class UpdateInstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        Log.i("AURA", "installazione stato=$status")
        UpdateInstallState.onResult(
            intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1),
            status,
            intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java),
        )
        UpdateMarker(context.filesDir).onResult(status)
    }
}
