package io.github.naturewhisp.aura

import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.Contents
import com.google.ai.edge.litertlm.Conversation
import com.google.ai.edge.litertlm.ConversationConfig
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import com.google.ai.edge.litertlm.ExperimentalApi
import com.google.ai.edge.litertlm.ExperimentalFlags
import com.google.ai.edge.litertlm.Message
import com.google.ai.edge.litertlm.SamplerConfig
import com.google.ai.edge.litertlm.ThinkingConfig
import java.io.File
import kotlin.random.Random

/** Gemma 4 E4B con LiteRT-LM. Solo GPU: il processore non regge il gioco. */
@OptIn(ExperimentalApi::class)
class E4bActor(private val cacheDir: File) {
    private var engine: Engine? = null
    private val lock = Any()
    private var running: Conversation? = null

    val isLoaded get() = engine != null

    fun load(modelPath: String) {
        if (engine != null) return
        ExperimentalFlags.enableSpeculativeDecoding = true
        val candidate = Engine(
            EngineConfig(modelPath, Backend.GPU(), maxNumTokens = CONTEXT_TOKENS, cacheDir = cacheDir.path),
        )
        try {
            candidate.initialize()
        } catch (e: Exception) {
            runCatching { candidate.close() }
            throw EngineException(EngineException.GPU, "La GPU del telefono non riesce ad avviare il modello.", e)
        }
        engine = candidate
    }

    /** Interrompe la risposta in corso, da qualunque thread. */
    fun cancel() = synchronized(lock) { running?.cancelProcess() }

    fun generate(
        messages: List<ChatMessage>,
        temperature: Double,
        maxTokens: Int,
        isCancelled: () -> Boolean,
    ): String {
        val loaded = engine ?: throw EngineException(EngineException.ENGINE, "Gemma 4 E4B non è caricato.")
        val trimmed = HistoryTrimmer.trim(messages)
        val system = trimmed.filter { it.role == "system" }.joinToString("\n\n") { it.content }
        val chat = trimmed.filter { it.role != "system" }
        val last = chat.lastOrNull() ?: throw EngineException(EngineException.ENGINE, "Richiesta senza messaggi.")
        val config = ConversationConfig(
            systemInstruction = Contents.of(system),
            initialMessages = chat.dropLast(1).map {
                if (it.role == "user") Message.user(it.content) else Message.model(Contents.of(it.content))
            },
            samplerConfig = if (temperature <= 0.0) {
                SamplerConfig(1, 1.0, 1.0, 0)
            } else {
                SamplerConfig(40, 0.95, temperature, Random.nextInt(100_000))
            },
            maxOutputToken = maxTokens,
            thinkingConfig = ThinkingConfig(false, 0),
        )
        return try {
            loaded.createConversation(config).use { conversation ->
                synchronized(lock) { running = conversation }
                try {
                    if (isCancelled()) "" else conversation.sendMessage(last.content).toString()
                } finally {
                    synchronized(lock) { running = null }
                }
            }
        } catch (e: Exception) {
            throw EngineException(EngineException.ENGINE, "Gemma 4 E4B non ha completato la risposta.", e)
        }
    }

    fun unload() {
        engine?.close()
        engine = null
    }

    companion object {
        /** Il prompt più lungo visto nei replay non sta in 2.048 token con la risposta. */
        const val CONTEXT_TOKENS = 4096
    }
}
