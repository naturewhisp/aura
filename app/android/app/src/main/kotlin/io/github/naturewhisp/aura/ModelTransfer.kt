package io.github.naturewhisp.aura

import java.util.concurrent.Executors

/** Stato del trasferimento in corso, unico per il processo e letto dall'interfaccia. */
object ModelTransfer {
    enum class Phase { IDLE, DOWNLOADING, VERIFYING, IMPORTING, FAILED }

    /** Un solo thread: un lavoro riavviato aspetta che il precedente abbia chiuso il file. */
    val queue = Executors.newSingleThreadExecutor { Thread(it, "aura-model") }

    @Volatile var phase = Phase.IDLE
        private set

    /** File a cui si riferisce lo stato: modello di gioco e voce usano lo stesso canale. */
    @Volatile var fileName: String? = null
        private set

    @Volatile var bytes = 0L

    @Volatile var errorCode: String? = null
        private set

    val isBusy get() = phase == Phase.DOWNLOADING || phase == Phase.VERIFYING || phase == Phase.IMPORTING

    fun enter(next: Phase, startBytes: Long = bytes, file: String? = fileName) {
        fileName = file
        bytes = startBytes
        errorCode = null
        phase = next
    }

    fun fail(error: Throwable) {
        errorCode = (error as? EngineException)?.code ?: EngineException.ENGINE
        phase = Phase.FAILED
    }
}
