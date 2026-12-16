package io.github.naturewhisp.aura

import org.junit.Assert.assertEquals
import org.junit.Test

class HistoryTrimmerTest {
    private val system = ChatMessage("system", "s".repeat(5000))
    private fun user(text: String) = ChatMessage("user", text)
    private fun model(text: String) = ChatMessage("assistant", text)

    @Test fun `cronologia vuota invariata`() {
        val messages = listOf(system, user("ciao"))
        assertEquals(messages, HistoryTrimmer.trim(messages))
    }

    @Test fun `cronologia corta invariata`() {
        val messages = listOf(system, user("a"), model("b"), user("c"))
        assertEquals(messages, HistoryTrimmer.trim(messages))
    }

    @Test fun `cronologia lunga perde gli scambi piu vecchi a coppie`() {
        val long = "x".repeat(40)
        val messages = listOf(system, user("1$long"), model("1$long"), user("2$long"), model("2$long"), user("ora"))
        assertEquals(
            listOf(system, user("2$long"), model("2$long"), user("ora")),
            HistoryTrimmer.trim(messages, maxChars = 100),
        )
    }

    @Test fun `ultimo messaggio conservato anche oltre il limite`() {
        val huge = user("y".repeat(500))
        assertEquals(
            listOf(system, huge),
            HistoryTrimmer.trim(listOf(system, user("a"), model("b"), huge), maxChars = 100),
        )
    }
}
