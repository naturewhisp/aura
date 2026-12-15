package io.github.naturewhisp.aura

import android.content.Context
import android.os.SystemClock
import android.util.Log
import java.io.File
import java.util.concurrent.Executors
import kotlinx.coroutines.runBlocking

/**
 * Motori di gioco, unici per tutto il processo: ricreando l'Activity i modelli restano caricati.
 *
 * Ogni operazione passa da un solo thread dedicato, mai da quello dell'interfaccia.
 */
class InferenceEngine private constructor(cacheDir: File) {
    private val queue = Executors.newSingleThreadExecutor { Thread(null, it, "aura-llm", STACK_BYTES) }
    private val nano = NanoEvaluator()
    private val e4b = E4bActor(cacheDir)

    /** Esegue [block] sul thread dei modelli e consegna l'esito a [onResult]. */
    fun <T> submit(name: String, onResult: (Result<T>) -> Unit, block: InferenceEngine.() -> T) {
        queue.execute {
            val start = SystemClock.elapsedRealtime()
            val result = runCatching { block() }
            val outcome = result.exceptionOrNull()?.let { (it as? EngineException)?.code ?: it.javaClass.simpleName }
            Log.i(TAG, "$name ms=${SystemClock.elapsedRealtime() - start} esito=${outcome ?: "ok"}")
            onResult(result)
        }
    }

    fun load(modelPath: String, sizeBytes: Long, sha256: String): Map<String, Any> {
        ModelFile(File(modelPath), sizeBytes, sha256).verify()
        e4b.load(modelPath)
        return mapOf(
            "evaluatorReady" to runBlocking { nano.load() },
            "actorReady" to true,
            "contextTokens" to E4bActor.CONTEXT_TOKENS,
        )
    }

    fun generate(modelId: String, messages: List<ChatMessage>, temperature: Double, maxTokens: Int): String =
        when (modelId) {
            NANO_ID -> runBlocking { nano.generate(messages, maxTokens) }
            E4B_ID -> e4b.generate(messages, temperature, maxTokens)
            else -> throw EngineException(EngineException.ENGINE, "Modello sconosciuto.")
        }

    fun unload() {
        nano.unload()
        e4b.unload()
    }

    companion object {
        const val NANO_ID = "gemini-nano"
        const val E4B_ID = "gemma-4-e4b-it"
        private const val TAG = "AURA"
        private const val STACK_BYTES = 16L shl 20

        @Volatile private var instance: InferenceEngine? = null

        fun get(context: Context): InferenceEngine = instance ?: synchronized(this) {
            instance ?: InferenceEngine(context.applicationContext.cacheDir).also { instance = it }
        }
    }
}
