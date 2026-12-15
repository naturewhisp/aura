package io.github.naturewhisp.aura

/**
 * Errore del motore con un codice stabile per il lato Dart.
 *
 * [message] non deve mai contenere percorsi locali: arriva fino all'interfaccia e ai log.
 */
class EngineException(val code: String, message: String, cause: Throwable? = null) : Exception(message, cause) {
    companion object {
        const val BACKGROUND = "background"
        const val CANCELLED = "cancelled"
        const val QUOTA = "quota"
        const val GPU = "gpu"
        const val MODEL_MISSING = "modelMissing"
        const val MODEL_CORRUPT = "modelCorrupt"
        const val ENGINE = "engine"
        const val NANO_MISSING = "nanoMissing"
        const val NO_SPACE = "noSpace"
        const val DOWNLOAD = "download"
        const val BUSY = "busy"
    }
}
