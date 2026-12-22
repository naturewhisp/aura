package io.github.naturewhisp.aura

import java.io.File
import java.io.InputStream
import java.security.MessageDigest

/** Un file accettato: indirizzo, nome, dimensione e impronta arrivano dal lato Dart. */
data class ModelSpec(
    val url: String,
    val fileName: String,
    val sizeBytes: Long,
    val sha256: String,
    /** Sottocartella della memoria dell'app: [MODELS] o [UPDATES]. */
    val folder: String = MODELS,
) {
    init {
        require(folder == MODELS || folder == UPDATES) { "Cartella non prevista." }
        require(isPlainFileName(fileName)) { "Nome di file non valido." }
    }

    val isUpdate get() = folder == UPDATES

    fun isSameFile(other: ModelSpec) = fileName == other.fileName && folder == other.folder

    companion object {
        const val MODELS = "models"
        const val UPDATES = "updates"
    }
}

/** I nomi arrivano da Dart: vale solo un file dentro la sua cartella, senza percorsi. */
internal fun isPlainFileName(name: String) =
    name.isNotEmpty() && name != "." && ".." !in name && '/' !in name && '\\' !in name

/** File scaricato nella memoria privata dell'app: definitivo, parte scaricata e cache della GPU. */
class ModelStore(private val filesDir: File, private val cacheDir: File, val spec: ModelSpec) {
    private val dir = File(filesDir, spec.folder)
    private val file = File(dir, spec.fileName)
    private val importing = File(dir, spec.fileName + IMPORT)
    private val model = ModelFile(file, spec.sizeBytes, spec.sha256)
    val part = File(dir, spec.fileName + PART)
    val path: String get() = file.path

    /** Il file c'è ed è intero; l'impronta si controlla all'installazione e al caricamento. */
    val isPresent get() = file.length() == spec.sizeBytes
    val partBytes get() = part.length()

    /** Di [filesDir], che esiste sempre: di una cartella ancora da creare Android direbbe zero. */
    val freeBytes get() = filesDir.usableSpace

    /** Byte da liberare per scaricare e installare un aggiornamento; 0 se lo spazio basta. */
    fun missingUpdateBytes(freeBytes: Long = this.freeBytes) =
        missingUpdateBytes(spec.sizeBytes, if (isPresent) spec.sizeBytes else partBytes, freeBytes)

    fun prepare() {
        dir.mkdirs()
    }

    /** Controlla la parte completa e la rende definitiva. Se è alterata la elimina. */
    fun installPart(stopped: () -> Boolean = { false }) {
        val hash = part.inputStream().use { digest(it, stopped) } ?: return
        if (hash != spec.sha256) {
            part.delete()
            throw corrupt()
        }
        install(part)
    }

    /** Copia il modello da [source] controllandolo nello stesso passaggio. */
    fun import(source: InputStream, onBytes: (Long) -> Unit = {}) {
        prepare()
        if (freeBytes < spec.sizeBytes) {
            throw EngineException(EngineException.NO_SPACE, "Spazio insufficiente per copiare il modello.")
        }
        try {
            val hash = importing.outputStream().use { out ->
                digest(source) { buffer, count, total ->
                    if (total > spec.sizeBytes) throw corrupt()
                    out.write(buffer, 0, count)
                    onBytes(total)
                }.also { out.fd.sync() }
            }
            if (importing.length() != spec.sizeBytes || hash != spec.sha256) throw corrupt()
            install(importing)
            part.delete()
        } finally {
            importing.delete()
        }
    }

    /** Rilegge tutto il file e ne ricontrolla l'impronta, anche se era già stata accettata. */
    fun verify() {
        model.clearVerified()
        model.verify()
    }

    fun discardPart() {
        part.delete()
    }

    /** Elimina modello, parte scaricata e cache della GPU. */
    fun deleteAll() {
        model.clearVerified()
        file.delete()
        part.delete()
        importing.delete()
        clearGpuCache()
    }

    private fun install(source: File) {
        // La cache della GPU del file precedente non serve più e non si cancella da sola.
        clearGpuCache()
        model.clearVerified()
        if (!source.renameTo(file)) {
            throw EngineException(EngineException.ENGINE, "Il modello non può essere installato.")
        }
        model.markVerified()
    }

    private fun clearGpuCache() {
        cacheDir.listFiles { f -> f.isFile && f.name.startsWith(spec.fileName) }?.forEach { it.delete() }
    }

    private fun corrupt() = EngineException(
        EngineException.MODEL_CORRUPT,
        "Il file non è quello previsto, oppure è incompleto o alterato.",
    )

    companion object {
        /** Aggiunta al nome della parte scaricata. */
        const val PART = ".part"

        /** Aggiunta al nome della copia che un'importazione sta scrivendo. */
        const val IMPORT = ".import"
    }
}

/** Spazio da lasciare libero durante un aggiornamento: serve al telefono e all'installazione di Android. */
private const val UPDATE_MARGIN_BYTES = 500_000_000L

/** Oltre al file da scaricare serve posto per la copia che Android ne fa installando. */
internal fun missingUpdateBytes(sizeBytes: Long, savedBytes: Long, freeBytes: Long): Long {
    val remaining = (sizeBytes - savedBytes).coerceAtLeast(0)
    return (remaining + sizeBytes + UPDATE_MARGIN_BYTES - freeBytes).coerceAtLeast(0)
}

/** SHA-256 di [input] a blocchi; null se interrotta da [stopped]. */
internal fun digest(
    input: InputStream,
    stopped: () -> Boolean = { false },
    onBlock: (ByteArray, Int, Long) -> Unit = { _, _, _ -> },
): String? {
    val digest = MessageDigest.getInstance("SHA-256")
    val buffer = ByteArray(4 shl 20)
    var total = 0L
    while (true) {
        if (stopped()) return null
        val count = input.read(buffer)
        if (count < 0) break
        digest.update(buffer, 0, count)
        total += count
        onBlock(buffer, count, total)
    }
    return digest.digest().joinToString("") { "%02x".format(it) }
}
