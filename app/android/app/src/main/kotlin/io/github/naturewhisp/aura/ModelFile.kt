package io.github.naturewhisp.aura

import java.io.File
import java.security.MessageDigest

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
        if (digest() != sha256) throw corrupt()
        marker.writeText(fingerprint)
    }

    private fun corrupt() =
        EngineException(EngineException.MODEL_CORRUPT, "Il file del modello è incompleto o alterato.")

    private fun digest(): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(4 shl 20)
        file.inputStream().use { input ->
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                digest.update(buffer, 0, read)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }
}
