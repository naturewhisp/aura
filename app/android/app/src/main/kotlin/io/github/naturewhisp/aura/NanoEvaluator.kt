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
import kotlinx.coroutines.delay

/** Gemini Nano tramite AICore: il modello è gestito da Android, fuori dalla memoria dell'app. */
class NanoEvaluator {
    private var model: GenerativeModel? = null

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

    suspend fun generate(messages: List<ChatMessage>, maxTokens: Int): String {
        val nano = model ?: throw EngineException(EngineException.ENGINE, "Gemini Nano non è caricato.")
        val system = messages.filter { it.role == "system" }.joinToString("\n\n") { it.content }
        val chat = messages.filter { it.role != "system" }.map { message ->
            val role = if (message.role == "user") Content.Role.USER else Content.Role.MODEL
            content(role) { addPart(TextPart(message.content)) }
        }
        val request = GenerateContentRequest.Builder(chat).apply {
            systemInstruction = SystemInstruction(system)
            temperature = 0f
            topK = 1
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
        val TRANSIENT = setOf(ErrorCode.BUSY, ErrorCode.BACKGROUND_USE_BLOCKED)
    }
}
