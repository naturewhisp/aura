package io.github.naturewhisp.aura

import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/**
 * Scarica il modello riprendendo sempre dalla parte già presente.
 *
 * Ogni tentativo riparte dall'indirizzo originale, perché quello finale di Hugging Face scade dopo circa un'ora.
 * Gli errori di rete si ritentano finché non si chiama [stop]; gli altri escono come [EngineException].
 */
class ModelDownloader(
    private val store: ModelStore,
    private val open: (URL) -> HttpURLConnection,
    private val onBytes: (Long) -> Unit = {},
    private val onVerify: () -> Unit = {},
    private val sleep: (Long) -> Unit = Thread::sleep,
    private val freeBytes: () -> Long = { store.freeBytes },
) {
    @Volatile private var stopped = false
    @Volatile private var connection: HttpURLConnection? = null

    /** Interrompe il trasferimento conservando la parte scaricata. */
    fun stop() {
        stopped = true
        connection?.disconnect()
    }

    /** Restituisce true se il modello è installato, false se è stato fermato. */
    fun run(): Boolean {
        if (store.isPresent) return true
        store.prepare()
        // Il lavoro può partire giorni dopo la richiesta, quando torna il Wi-Fi.
        if (store.spec.isUpdate && store.missingUpdateBytes(freeBytes()) > 0) throw noSpace()
        var wait = FIRST_WAIT_MS
        while (!stopped && store.partBytes != store.spec.sizeBytes) {
            val before = store.partBytes
            try {
                transfer()
            } catch (e: IOException) {
                if (stopped) break
                if (freeBytes() < MIN_FREE_BYTES) {
                    throw noSpace(e)
                }
                if (store.partBytes > before) wait = FIRST_WAIT_MS
                pause(wait)
                wait = (wait * 2).coerceAtMost(MAX_WAIT_MS)
            }
        }
        if (stopped) return false
        onVerify()
        store.installPart { stopped }
        return store.isPresent
    }

    /** Un aggiornamento riparte da solo: la sua parte non deve tenere occupato lo spazio che manca. */
    private fun noSpace(cause: IOException? = null): EngineException {
        if (store.spec.isUpdate) store.discardPart()
        return EngineException(EngineException.NO_SPACE, "Spazio insufficiente per il download.", cause)
    }

    private fun transfer() {
        if (store.partBytes > store.spec.sizeBytes) store.discardPart()
        val from = store.partBytes
        val http = open(URL(store.spec.url))
        connection = http
        try {
            http.connectTimeout = 15_000
            http.readTimeout = 20_000
            // Senza If-Range: un rifiuto farebbe ripartire da zero. Decide la SHA-256 finale.
            if (from > 0) http.setRequestProperty("Range", "bytes=$from-")
            val code = http.responseCode
            val resumed = code == HttpURLConnection.HTTP_PARTIAL
            when {
                resumed -> if (http.getHeaderField("Content-Range") != expectedRange(from)) throw unexpected()
                code == HttpURLConnection.HTTP_OK ->
                    if (http.contentLengthLong != store.spec.sizeBytes) throw unexpected()
                code in 400..499 && code != 408 && code != 429 ->
                    throw EngineException(EngineException.DOWNLOAD, "Il server ha rifiutato il download (codice $code).")
                else -> throw IOException("HTTP $code")
            }
            copy(http, append = resumed)
        } finally {
            connection = null
            http.disconnect()
        }
    }

    private fun copy(http: HttpURLConnection, append: Boolean) {
        http.inputStream.use { input ->
            var total = if (append) store.partBytes else 0L
            FileOutputStream(store.part, append).use { out ->
                val buffer = ByteArray(1 shl 20)
                while (!stopped) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    out.write(buffer, 0, count)
                    total += count
                    onBytes(total)
                }
                out.fd.sync()
            }
            if (!stopped && total < store.spec.sizeBytes) throw IOException("Connessione chiusa in anticipo")
        }
    }

    /** Attende a piccoli passi, così un arresto non resta in coda. */
    private fun pause(millis: Long) {
        var left = millis
        while (left > 0 && !stopped) {
            sleep(left.coerceAtMost(STEP_MS))
            left -= STEP_MS
        }
    }

    private fun expectedRange(from: Long) = "bytes $from-${store.spec.sizeBytes - 1}/${store.spec.sizeBytes}"

    private fun unexpected() =
        EngineException(EngineException.DOWNLOAD, "Il server offre un file diverso da quello previsto.")

    private companion object {
        const val FIRST_WAIT_MS = 1_000L
        const val MAX_WAIT_MS = 30_000L
        const val STEP_MS = 250L
        const val MIN_FREE_BYTES = 16L shl 20
    }
}
