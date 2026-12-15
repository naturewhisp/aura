package io.github.naturewhisp.aura

/** Messaggio di una conversazione, nel formato usato dal core Dart. */
data class ChatMessage(val role: String, val content: String)

/**
 * Accorcia la cronologia inviata all'Attore.
 *
 * Toglie gli scambi più vecchi, sempre a coppie, finché la conversazione supera [MAX_CHARS].
 * Le istruzioni di sistema e l'ultimo messaggio non si toccano mai.
 */
object HistoryTrimmer {
    /** Caratteri di conversazione conservati, escluse le istruzioni di sistema. */
    const val MAX_CHARS = 3000

    fun trim(messages: List<ChatMessage>, maxChars: Int = MAX_CHARS): List<ChatMessage> {
        val system = messages.filter { it.role == "system" }
        var chat = messages.filter { it.role != "system" }
        while (chat.size > 2 && chat.sumOf { it.content.length } > maxChars) chat = chat.drop(2)
        return system + chat
    }
}
