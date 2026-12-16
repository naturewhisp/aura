package io.github.naturewhisp.aura

import java.io.File

/**
 * File del modello con dimensione e SHA-256 attese.
 *
 * Il controllo completo si ripete solo se il file è cambiato: l'esito resta in un segnaposto accanto.
 */
class ModelFile(private val file: File, private val sizeBytes: Long, private val sha256: String) {
    private val marker = File(file.path + ".verified")
    private val fingerprint get() = "$sha256:${file.length()}:${file.lastModified()}"

    /** Verifica il file oppure lancia [EngineException]. */
    fun verify() {
        if (!file.isFile) throw EngineException(EngineException.MODEL_MISSING, "Modello non presente sul telefono.")
        if (file.length() != sizeBytes) throw corrupt()
        if (marker.isFile && marker.readText() == fingerprint) return
        marker.delete()
        if (file.inputStream().use { digest(it) } != sha256) throw corrupt()
        markVerified()
    }

    /** Da chiamare solo dopo aver controllato la SHA-256 del contenuto. */
    fun markVerified() = marker.writeText(fingerprint)

    fun clearVerified() {
        marker.delete()
    }

    private fun corrupt() =
        EngineException(EngineException.MODEL_CORRUPT, "Il file del modello è incompleto o alterato.")
}
