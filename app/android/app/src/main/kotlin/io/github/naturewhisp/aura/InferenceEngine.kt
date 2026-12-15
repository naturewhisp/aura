package io.github.naturewhisp.aura

import android.app.ActivityManager
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.res.Configuration
import android.os.SystemClock
import android.util.Log
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.runBlocking

/**
 * Motori di gioco, unici per tutto il processo: ricreando l'Activity i modelli restano caricati.
 *
 * Ogni operazione passa da un solo thread dedicato, mai da quello dell'interfaccia.
 */
class InferenceEngine private constructor(private val context: Context) : ComponentCallbacks2 {
    private val queue = Executors.newSingleThreadExecutor { Thread(null, it, "aura-llm", STACK_BYTES) }
    private val nano = NanoModel()
    private val e4b = E4bActor(context.cacheDir)

    /** Modello da tenere pronto: resta indicato anche quando la memoria è stata liberata. */
    @Volatile private var e4bPath: String? = null

    /** Cresce a ogni annullamento: le richieste accodate prima non partono. */
    private val cancellations = AtomicInteger()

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

    /** Carica Nano ed E4B; se Nano manca, E4B copre entrambi i ruoli. */
    fun load(modelPath: String, sizeBytes: Long, sha256: String): Map<String, Any> {
        ModelFile(File(modelPath), sizeBytes, sha256).verify()
        e4b.load(modelPath)
        e4bPath = modelPath
        return mapOf(
            "nanoReady" to runBlocking { nano.load() },
            "e4bReady" to true,
            "contextTokens" to E4bActor.CONTEXT_TOKENS,
        )
    }

    /** Modalità veloce: solo Nano, senza tenere E4B in memoria. */
    fun loadNanoOnly(): Map<String, Any> {
        releaseE4b()
        if (!runBlocking { nano.load() }) {
            throw EngineException(EngineException.NANO_MISSING, "Gemini Nano non è pronto su questo telefono.")
        }
        return mapOf("nanoReady" to true, "e4bReady" to false, "contextTokens" to 0)
    }

    fun nanoStatus(): String = runBlocking { nano.status() }

    /** Avvia il download di Nano, gestito da Android, senza occupare la coda dei modelli. */
    fun startNanoDownload() {
        Thread({
            val outcome = runCatching { runBlocking { nano.download() } }
            Log.i(TAG, "nano download esito=${outcome.exceptionOrNull()?.javaClass?.simpleName ?: "ok"}")
        }, "aura-nano-download").start()
    }

    /** Elimina un file scaricato; se è il modello in uso, prima lo toglie dalla memoria. */
    fun deleteModel(store: ModelStore) {
        if (store.path == e4bPath) releaseE4b()
        store.deleteAll()
    }

    /** Contrassegno da prendere alla richiesta: se cambia, la risposta non serve più. */
    fun ticket(): Int = cancellations.get()

    /** Annulla la risposta in corso e quelle in coda, senza aspettare la coda. */
    fun cancel() {
        cancellations.incrementAndGet()
        nano.cancel()
        e4b.cancel()
    }

    fun generate(
        ticket: Int,
        modelId: String,
        messages: List<ChatMessage>,
        temperature: Double,
        maxTokens: Int,
    ): String {
        val isCancelled = { ticket != cancellations.get() }
        val answer = runCatching {
            if (isCancelled()) return@runCatching ""
            when (modelId) {
                NANO_ID -> runBlocking { nano.generate(messages, temperature, maxTokens, isCancelled) }
                E4B_ID -> {
                    // Può essere stato tolto dalla memoria mentre l'app era in secondo piano.
                    e4bPath?.let(e4b::load)
                    e4b.generate(messages, temperature, maxTokens, isCancelled)
                }
                else -> throw EngineException(EngineException.ENGINE, "Modello sconosciuto.")
            }
        }
        if (isCancelled()) throw EngineException(EngineException.CANCELLED, "Risposta annullata.")
        return answer.getOrThrow()
    }

    fun unload() {
        nano.unload()
        releaseE4b()
    }

    private fun releaseE4b() {
        e4bPath = null
        e4b.unload()
    }

    /** L'app torna visibile: se la memoria era stata liberata, ricarica il modello. */
    fun onForeground() {
        if (e4bPath == null) return
        submit<Unit>("restore", onResult = {}) {
            e4bPath?.let { if (!e4b.isLoaded) e4b.load(it) }
        }
    }

    /**
     * L'app è in secondo piano. Se la memoria scarseggia si libera E4B: Android chiude per
     * primi i programmi che ne occupano di più, e ricaricare costa meno che ripartire.
     */
    override fun onTrimMemory(level: Int) {
        if (level < ComponentCallbacks2.TRIM_MEMORY_BACKGROUND || e4bPath == null) return
        val memory = ActivityManager.MemoryInfo()
        context.getSystemService(ActivityManager::class.java).getMemoryInfo(memory)
        val scarce = memory.lowMemory || memory.availMem < memory.totalMem / SCARCE_FRACTION
        Log.i(TAG, "trim livello=$level liberi=${memory.availMem shr 20}MB scarsa=$scarce")
        if (scarce) submit<Unit>("release", onResult = {}) { e4b.unload() }
    }

    override fun onConfigurationChanged(newConfig: Configuration) = Unit

    @Deprecated("Sostituito da onTrimMemory, ma ancora richiesto dall'interfaccia.")
    override fun onLowMemory() = Unit

    companion object {
        const val NANO_ID = "gemini-nano"
        const val E4B_ID = "gemma-4-e4b-it"
        private const val TAG = "AURA"
        private const val STACK_BYTES = 16L shl 20

        /** Sotto un quarto di memoria libera si considera scarsa. */
        private const val SCARCE_FRACTION = 4

        @Volatile private var instance: InferenceEngine? = null

        fun get(context: Context): InferenceEngine = instance ?: synchronized(this) {
            instance ?: InferenceEngine(context.applicationContext).also {
                context.applicationContext.registerComponentCallbacks(it)
                instance = it
            }
        }
    }
}
