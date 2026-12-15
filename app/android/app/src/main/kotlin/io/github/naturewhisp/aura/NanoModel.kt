package io.github.naturewhisp.aura

import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.common.GenAiException
import com.google.mlkit.genai.common.GenAiException.ErrorCode
import com.google.mlkit.genai.prompt.Content
import com.google.mlkit.genai.prompt.GenerateContentRequest
import com.google.mlkit.genai.prompt.Generation
import com.google.mlkit.genai.prompt.GenerativeModel
import com.google.mlkit.genai.prompt.SystemInstruction
import com.google.mlkit.genai.prompt.TextPart
import com.google.mlkit.genai.prompt.content
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collect

/** Gemini Nano tramite AICore: il modello è gestito da Android, fuori dalla memoria dell'app. */
class NanoModel {
    private var model: GenerativeModel? = null

    @Volatile private var running: Job? = null

    /** Prepara Nano. Restituisce false se il telefono non lo offre o non l'ha ancora scaricato. */
    suspend fun load(): Boolean {
        if (model != null) return true
        return try {
            val candidate = Generation.getClient()
            if (candidate.checkStatus() != FeatureStatus.AVAILABLE) return false
            candidate.warmup()
            model = candidate
            true
        } catch (e: GenAiException) {
            false
        }
    }

    /** Stato di Nano su questo telefono, con i nomi usati dal lato Dart. */
    suspend fun status(): String {
        val client = model ?: Generation.getClient()
        return try {
            when (client.checkStatus()) {
                FeatureStatus.AVAILABLE -> "available"
                FeatureStatus.DOWNLOADABLE -> "downloadable"
                FeatureStatus.DOWNLOADING -> "downloading"
                else -> "unavailable"
            }
        } catch (e: GenAiException) {
            "unavailable"
        } finally {
            if (client !== model) client.close()
        }
    }

    /** Chiede ad Android di scaricare Nano; ritorna a download concluso o fallito. */
    suspend fun download() {
        val client = Generation.getClient()
        try {
            client.download().collect()
        } finally {
            client.close()
        }
    }

    /** Interrompe la risposta in corso, da qualunque thread. */
    fun cancel() {
        running?.cancel()
    }

    suspend fun generate(
        messages: List<ChatMessage>,
        requested: Double,
        maxTokens: Int,
        isCancelled: () -> Boolean,
    ): String = coroutineScope {
        val job = coroutineContext[Job]
        running = job
        try {
            // Un annullamento arrivato prima di registrare il lavoro vale lo stesso.
            if (isCancelled()) job?.cancel()
            answer(messages, requested, maxTokens)
        } finally {
            running = null
        }
    }

    private suspend fun answer(messages: List<ChatMessage>, requested: Double, maxTokens: Int): String {
        val nano = model ?: throw EngineException(EngineException.ENGINE, "Gemini Nano non è caricato.")
        val system = messages.filter { it.role == "system" }.joinToString("\n\n") { it.content }
        val chat = messages.filter { it.role != "system" }.map { message ->
            val role = if (message.role == "user") Content.Role.USER else Content.Role.MODEL
            content(role) { addPart(TextPart(message.content)) }
        }
        val request = GenerateContentRequest.Builder(chat).apply {
            systemInstruction = SystemInstruction(system)
            temperature = requested.toFloat()
            topK = if (requested <= 0.0) 1 else 40
            maxOutputTokens = maxTokens
            enableThinking = false
        }.build()

        var attempt = 0
        while (true) {
            try {
                return nano.generateContent(request).candidates.firstOrNull()?.text.orEmpty()
            } catch (e: GenAiException) {
                attempt++
                if (e.errorCode !in TRANSIENT || attempt >= MAX_ATTEMPTS) throw e.toEngineException()
                val wait = maxOf(e.retryDelay?.toMillis() ?: 0L, RETRY_STEP_MS * attempt)
                delay(wait.coerceAtMost(MAX_WAIT_MS))
            }
        }
    }

    fun unload() {
        model?.close()
        model = null
    }

    private fun GenAiException.toEngineException() = when (errorCode) {
        ErrorCode.BACKGROUND_USE_BLOCKED ->
            EngineException(EngineException.BACKGROUND, "Gemini Nano funziona solo con l'app in primo piano.", this)
        ErrorCode.PER_APP_BATTERY_USE_QUOTA_EXCEEDED ->
            EngineException(EngineException.QUOTA, "Quota di Gemini Nano esaurita.", this)
        else -> EngineException(EngineException.ENGINE, "Gemini Nano non ha risposto (codice $errorCode).", this)
    }

    private companion object {
        const val MAX_ATTEMPTS = 4
        const val RETRY_STEP_MS = 3000L
        const val MAX_WAIT_MS = 10_000L

        /** In secondo piano non si insiste: il lato Dart aspetta il ritorno e ripete. */
        val TRANSIENT = setOf(ErrorCode.BUSY)
    }
}
