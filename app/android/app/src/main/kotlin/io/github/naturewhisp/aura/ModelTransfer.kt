package io.github.naturewhisp.aura

import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

enum class TransferPhase {
    IDLE, DOWNLOADING, VERIFYING, IMPORTING, FAILED;

    val isBusy get() = this == DOWNLOADING || this == VERIFYING || this == IMPORTING
}

/** Ultimo stato di una cartella: [fileName] dice a quale file si riferisce. */
data class TransferState(
    val phase: TransferPhase = TransferPhase.IDLE,
    val fileName: String? = null,
    val bytes: Long = 0,
    val errorCode: String? = null,
)

enum class DownloadDecision { START, ALREADY_RUNNING, REPLACE, BUSY }

/** Un solo lavoro alla volta: i modelli hanno la precedenza sugli aggiornamenti. */
fun decideDownload(currentFile: String?, currentFolder: String?, requested: ModelSpec): DownloadDecision = when {
    currentFile == null -> DownloadDecision.START
    currentFile == requested.fileName && currentFolder == requested.folder -> DownloadDecision.ALREADY_RUNNING
    currentFolder == ModelSpec.UPDATES -> DownloadDecision.REPLACE
    else -> DownloadDecision.BUSY
}

/**
 * Trasferimento in corso e stato di ogni cartella.
 *
 * Solo l'ultimo trasferimento registrato può scrivere lo stato: chi è stato sostituito o annullato
 * impiega ancora un momento a fermarsi e non deve sporcare quello nuovo.
 */
open class Transfers {
    private val lock = ReentrantLock()
    private val closed = lock.newCondition()
    private val states = ConcurrentHashMap<String, TransferState>()
    private var current: Transfer? = null

    /** Trasferimento che ha in mano i file, anche se già fermato. */
    private var writer: Transfer? = null

    inner class Transfer internal constructor(val spec: ModelSpec) {
        /** Interrompe la rete; si imposta subito dopo la registrazione. */
        var onStop: () -> Unit = {}

        @Volatile var isStopped = false
            private set

        /** Annullato dall'app: a differenza di un arresto deciso da Android, non deve ripartire. */
        internal var isCancelled = false

        val isCurrent get() = lock.withLock { current === this && !isCancelled }

        fun stop() {
            if (isStopped) return
            isStopped = true
            onStop()
        }

        fun enter(phase: TransferPhase, bytes: Long = state(spec.folder).bytes) {
            write { TransferState(phase, spec.fileName, bytes) }
        }

        /** Falso se il trasferimento non è più quello corrente. */
        fun progress(bytes: Long): Boolean = write { it.copy(bytes = bytes) }

        fun fail(error: Throwable) {
            val code = (error as? EngineException)?.code ?: EngineException.ENGINE
            write { it.copy(phase = TransferPhase.FAILED, errorCode = code) }
        }

        private fun write(change: (TransferState) -> TransferState): Boolean = lock.withLock {
            if (isCurrent) states[spec.folder] = change(state(spec.folder))
            isCurrent
        }
    }

    fun state(folder: String): TransferState = states[folder] ?: TransferState()

    /** File in corso di trasferimento, o null. */
    val active: ModelSpec? get() = lock.withLock { current?.spec?.takeIf { state(it.folder).phase.isBusy } }

    /** Un modello si sta scaricando, controllando o importando. Falso se aspetta soltanto la rete. */
    val isModelActive: Boolean get() = active?.isUpdate == false

    /** La coda è occupata da un aggiornamento non fermato, che può durare a lungo. */
    val isUpdateWriting: Boolean
        get() = lock.withLock { writer?.let { it.spec.isUpdate && !it.isStopped } ?: false }

    /** Registra un nuovo trasferimento e ferma quello precedente. */
    fun claim(spec: ModelSpec, bytes: Long, phase: TransferPhase = TransferPhase.IDLE): Transfer = lock.withLock {
        current?.let(::release)
        states[spec.folder] = TransferState(phase, spec.fileName, bytes)
        Transfer(spec).also { current = it }
    }

    /**
     * Registra il lavoro avviato da Android. Null se nel frattempo è stato sostituito o annullato:
     * l'avvio può arrivare in ritardo. In un processo nuovo non c'è nulla da confrontare.
     */
    fun startJob(spec: ModelSpec, bytes: Long): Transfer? = lock.withLock {
        val last = current
        val stale = last != null &&
            (last.isCancelled || !last.spec.isSameFile(spec) || state(spec.folder).phase == TransferPhase.IMPORTING)
        if (stale) null else claim(spec, bytes)
    }

    /** Annulla il download corrente se è tra quelli indicati. Un'importazione non si interrompe. */
    fun cancel(matches: (ModelSpec) -> Boolean) {
        lock.withLock {
            val last = current ?: return
            if (!matches(last.spec) || state(last.spec.folder).phase == TransferPhase.IMPORTING) return
            last.isCancelled = true
            release(last)
            // Un vecchio fallimento non deve ricomparire. Per i modelli invece l'interfaccia lo mostra ancora.
            if (last.spec.isUpdate) states.remove(last.spec.folder)
        }
    }

    /** Esegue [block], che scrive i file di [transfer]. Null, senza eseguirlo, se è già stato fermato. */
    fun <T> writing(transfer: Transfer, block: () -> T): T? {
        lock.withLock {
            if (transfer.isStopped) return null
            writer = transfer
        }
        try {
            return block()
        } finally {
            lock.withLock {
                writer = null
                closed.signalAll()
            }
        }
    }

    /**
     * Svuota la cartella degli aggiornamenti, tranne [keepFileName] e la sua parte, e dimentica lo stato del file
     * eliminato. Il segnaposto [UpdateMarker] resta: può servire a un'installazione in corso. Va chiamato dopo [cancel]
     * e fuori dal thread principale: aspetta che un download fermato chiuda il file, altrimenti lo ricreerebbe.
     */
    fun discardUpdates(filesDir: File, keepFileName: String?) {
        lock.withLock {
            while (writer?.let { it.isStopped && it.spec.isUpdate && it.spec.fileName != keepFileName } == true) {
                closed.await()
            }
            // Non annullato: è stato chiesto dopo questa pulizia.
            val newer = current?.takeIf { it.spec.isUpdate && !it.isCancelled }?.spec?.fileName
            val names = listOfNotNull(keepFileName, newer)
            val kept = names.flatMap { listOf(it, it + ModelStore.PART) } + UpdateMarker.NAME
            File(filesDir, ModelSpec.UPDATES).listFiles { file -> file.name !in kept }?.forEach(::remove)
            if (state(ModelSpec.UPDATES).fileName !in names) states.remove(ModelSpec.UPDATES)
        }
    }

    private fun release(transfer: Transfer) {
        transfer.stop()
        val folder = transfer.spec.folder
        if (state(folder).phase.isBusy) states[folder] = state(folder).copy(phase = TransferPhase.IDLE)
    }

    /** Prima si prova sempre a eliminare: così un collegamento si toglie senza seguirlo. */
    private fun remove(file: File) {
        if (file.delete()) return
        file.listFiles()?.forEach(::remove)
        file.delete()
    }
}

/** Trasferimenti del processo, letti dall'interfaccia. */
object ModelTransfer : Transfers() {
    /** Un solo thread: un lavoro riavviato aspetta che il precedente abbia chiuso il file. */
    val queue = Executors.newSingleThreadExecutor { Thread(it, "aura-model") }

    /**
     * Toglie le copie lasciate da un'importazione interrotta con il processo: occupano spazio e l'interfaccia non
     * le mostra. Le importazioni girano nella stessa coda, quindi qui nessuna sta scrivendo.
     */
    fun deleteOrphanImports(filesDir: File) = queue.execute {
        File(filesDir, ModelSpec.MODELS).listFiles { file -> file.name.endsWith(ModelStore.IMPORT) }
            ?.forEach { it.delete() }
    }
}
